library(ragnar)
library(dplyr)
library(stringr)
library(tibble)
library(DBI)

# Ensure GEMINI_API_KEY is available (falls back to GOOGLE_API_KEY if configured)
if (!nzchar(Sys.getenv("GEMINI_API_KEY")) && nzchar(Sys.getenv("GOOGLE_API_KEY"))) {
  Sys.setenv(GEMINI_API_KEY = Sys.getenv("GOOGLE_API_KEY"))
}
stopifnot("Set GEMINI_API_KEY in ~/.Renviron before running." = nzchar(Sys.getenv("GEMINI_API_KEY")))

# 1. Cleanly close any existing DuckDB connection and remove old store/WAL files
store_path <- "nyc_taxi_insights.ragnar.duckdb"

if (exists("store", envir = .GlobalEnv)) {
  try(DBI::dbDisconnect(get("store", envir = .GlobalEnv)@con, shutdown = TRUE), silent = TRUE)
  rm("store", envir = .GlobalEnv)
}

gc()
for (f in c(store_path, paste0(store_path, ".wal"))) {
  if (file.exists(f)) unlink(f, force = TRUE)
}

stopifnot(
  "Could not remove existing nyc_taxi_insights.ragnar.duckdb; restart your R session and try again." =
    !file.exists(store_path)
)

# 2. Helper function to ingest and standardize Markdown, Quarto, or PowerPoint sources
ingest_source <- function(file_path, source_type) {
  md_doc <- read_as_markdown(file_path)
  
  # Convert PowerPoint HTML slide markers into level-2 headings so markdown_chunk() splits per slide
  if (source_type == "slides_pptx") {
    md_text <- as.character(md_doc) |>
      str_replace_all("<!--\\s*Slide number:\\s*(\\d+)\\s*-->", "\n## Slide \\1\n")
    md_doc <- MarkdownDocument(md_text, origin = file_path)
  }
  
  chunks <- markdown_chunk(
    md_doc,
    target_size = NULL,                  # Keep each section/slide intact
    target_overlap = 0,                  # Prevent cohort bleed between slides/sections
    segment_by_heading_levels = c(1, 2, 3),
    context = TRUE,
    text = TRUE
  )
  
  # Convert S7 MarkdownDocumentChunks to a plain tibble before binding rows
  chunks_tbl <- as_tibble(chunks)
  
  if (!"context" %in% names(chunks_tbl)) chunks_tbl$context <- ""
  if (!"text" %in% names(chunks_tbl)) chunks_tbl$text <- ""
  
  chunks_tbl |>
    mutate(
      context     = coalesce(as.character(context), ""),
      text        = coalesce(as.character(text), ""),
      source_file = basename(file_path),
      source_type = source_type
    )
}

# 3. Ingest both the Markdown report and the PowerPoint presentation
chunks_md   <- ingest_source("Insights_and_Diagnostics.md", source_type = "report_md")
chunks_pptx <- ingest_source("DS6306_NYC_Taxi_Final_Presentation.pptx", source_type = "slides_pptx")

all_chunks <- bind_rows(chunks_md, chunks_pptx)

# 4. Enrich all chunks with analytical scope headers and structured metadata
chunks_enriched <- all_chunks |>
  mutate(
    heading_and_text = str_to_lower(paste(context, text)),
    
    # Tag the analytical domain across both Markdown headers and PPTX slides
    topic = case_when(
      str_detect(heading_and_text, "airport|jfk|lga|distance|tipping behavior") ~ "tipping_behavior",
      str_detect(heading_and_text, "prediction model|rmse|mae|r-squared|poly\\(") ~ "ols_model",
      str_detect(heading_and_text, "diagnostic|multicollinearity|vif|residual|q-q") ~ "diagnostics",
      TRUE ~ "general"
    ),
    
    # Enforce cohort boundaries (Model/Diagnostics exclude airports and cap tips at $25)
    cohort = case_when(
      topic %in% c("ols_model", "diagnostics") ~ "non_airport_cc_capped_25",
      TRUE ~ "all_cc_trips"
    ),
    
    # Map chunks/slides to your Shiny UI visualizations
    visual_id = case_when(
      str_detect(heading_and_text, "insight 1|jfk|lga") ~ "boxplot_airport_tip",
      str_detect(heading_and_text, "insight 2|0–1 mile|20\\+ miles") ~ "line_distance_bin_tip",
      str_detect(heading_and_text, "residual|q-q") ~ "diag_residuals_qq",
      TRUE ~ NA_character_
    ),
    
    # Prepend scope & provenance directly into `text` so both embeddings and ellmer tool calls see it
    text = paste0(
      "[Scope: 2024 NYC Yellow Taxi | Payment: Credit Card | Cohort: ", cohort,
      " | Source: ", source_type, "]\n",
      text
    )
  ) |>
  select(-heading_and_text) |>
  # Remove empty wrapper headings or blank title-only slides
  filter(
    str_squish(str_remove(text, "^\\[Scope:[^\\]]+\\]\\s*")) != "" &
      !str_detect(str_squish(str_remove(text, "^\\[Scope:[^\\]]+\\]\\s*")), "^#{1,3}\\s+[^\\n]+$")
  )

# 5. Create the local DuckDB vector + BM25 store using Gemini embeddings
store <- ragnar_store_create(
  location = store_path,
  embed = ragnar::embed_google_gemini(
    model = "gemini-embedding-001",
    task_type = "RETRIEVAL_DOCUMENT"
  ),
  extra_cols = tibble(
    source_file = character(),
    source_type = character(),
    topic       = character(),
    cohort      = character(),
    visual_id   = character()
  ),
  name = "nyc_taxi_knowledge",
  title = "2024 NYC Yellow Taxi Tipping Insights & OLS Diagnostics",
  version = 1
)

# 6. Insert unified chunks and build hybrid search indexes
ragnar_store_insert(store, chunks_enriched)
ragnar_store_build_index(store)

# --- Verification ---
print(chunks_enriched |> count(source_file, source_type, topic, cohort))

test_hits <- ragnar_retrieve(
  store,
  text = "How do airport trips compare to non-airport trips in tip rate and dollar amount?",
  top_k = 3
)

print(
  test_hits |>
    select(any_of(c("source_type", "topic", "cohort", "visual_id", "text"))) |>
    mutate(text = str_trunc(text, 120))
)