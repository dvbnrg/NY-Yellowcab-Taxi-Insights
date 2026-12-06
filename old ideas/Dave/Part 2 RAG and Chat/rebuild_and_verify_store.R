library(ragnar)
library(dplyr)
library(stringr)
library(tibble)
library(DBI)
library(duckdb)

# 1. Verify API key and input files
if (!nzchar(Sys.getenv("GEMINI_API_KEY")) && nzchar(Sys.getenv("GOOGLE_API_KEY"))) {
  Sys.setenv(GEMINI_API_KEY = Sys.getenv("GOOGLE_API_KEY"))
}
stopifnot("Set GEMINI_API_KEY in ~/.Renviron before running." = nzchar(Sys.getenv("GEMINI_API_KEY")))
stopifnot("Missing Insights_and_Diagnostics.md" = file.exists("Insights_and_Diagnostics.md"))
stopifnot("Missing DS6306_NYC_Taxi_Final_Presentation.pptx" = file.exists("DS6306_NYC_Taxi_Final_Presentation.pptx"))

store_path <- "nyc_taxi_insights.ragnar.duckdb"

release_duckdb_instance <- function(path) {
  if (exists("store", envir = .GlobalEnv)) {
    st_obj <- get("store", envir = .GlobalEnv)
    con_obj <- tryCatch(S7::prop(st_obj, "con"), error = function(e) NULL)
    if (!is.null(con_obj)) {
      try(DBI::dbDisconnect(con_obj, shutdown = TRUE), silent = TRUE)
    }
    rm("store", envir = .GlobalEnv)
  }
  gc()
  try(duckdb::duckdb_shutdown(duckdb::duckdb(path)), silent = TRUE)
}

# 2. Extract chunks explicitly via start/end offsets with text column fallback
ingest_source <- function(file_path, source_type) {
  md_doc <- read_as_markdown(file_path)
  raw_md <- paste(as.character(md_doc), collapse = "\n")
  
  if (source_type == "slides_pptx") {
    raw_md <- str_replace_all(raw_md, "<!--\\s*Slide number:\\s*(\\d+)\\s*-->", "\n## Slide \\1\n")
    md_doc <- MarkdownDocument(raw_md, origin = file_path)
  }
  
  ch <- markdown_chunk(
    md_doc,
    target_size = NULL,
    target_overlap = 0,
    segment_by_heading_levels = c(1, 2, 3),
    context = TRUE,
    text = TRUE
  )
  
  as_tibble(ch) |>
    mutate(
      context     = coalesce(as.character(context), ""),
      col_text    = str_squish(coalesce(as.character(text), "")),
      slice_text  = str_squish(coalesce(substring(raw_md, start, end), "")),
      clean_text  = if_else(nzchar(col_text), col_text, slice_text),
      source_file = basename(file_path),
      source_type = source_type
    ) |>
    filter(nzchar(clean_text)) |>
    select(context, clean_text, source_file, source_type)
}

chunks_enriched <- bind_rows(
  ingest_source("Insights_and_Diagnostics.md", "report_md"),
  ingest_source("DS6306_NYC_Taxi_Final_Presentation.pptx", "slides_pptx")
) |>
  mutate(
    .haystack = str_to_lower(paste(context, clean_text)),
    topic = case_when(
      str_detect(.haystack, "airport|jfk|lga|distance|tipping behavior|fare") ~ "tipping_behavior",
      str_detect(.haystack, "prediction model|rmse|mae|r-squared|poly\\(|regression|validation") ~ "ols_model",
      str_detect(.haystack, "diagnostic|multicollinearity|vif|residual|q-q|cleaning|dataset") ~ "diagnostics",
      TRUE ~ "general"
    ),
    cohort = case_when(
      topic %in% c("ols_model", "diagnostics") ~ "non_airport_cc_capped_25",
      TRUE ~ "all_cc_trips"
    ),
    visual_id = case_when(
      str_detect(.haystack, "insight 1|jfk|lga") ~ "boxplot_airport_tip",
      str_detect(.haystack, "insight 2|0–1 mile|20\\+ miles|distance") ~ "line_distance_bin_tip",
      str_detect(.haystack, "residual|q-q") ~ "diag_residuals_qq",
      TRUE ~ NA_character_
    ),
    text = paste0(
      "[Scope: 2024 NYC Yellow Taxi | Payment: Credit Card | Cohort: ", cohort,
      " | Source: ", source_type, "]\n",
      clean_text
    )
  ) |>
  select(context, text, source_file, source_type, topic, cohort, visual_id)

cat("Prepared chunks:", nrow(chunks_enriched), "\n")
stopifnot("No chunks remained after filtering." = nrow(chunks_enriched) > 0)

# 3. Release any cached DuckDB instance and delete existing store/WAL files
release_duckdb_instance(store_path)
for (f in c(store_path, paste0(store_path, ".wal"))) {
  if (file.exists(f)) unlink(f, force = TRUE)
}
stopifnot("Existing DuckDB file could not be removed; restart R first." = !file.exists(store_path))

# 4. Create store, insert chunks, and build VSS + BM25 indexes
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

ragnar_store_insert(store, chunks_enriched)
ragnar_store_build_index(store)

# 5. Verify row count and retrieval
cat("\n--- DuckDB Row Count ---\n")
con_verify <- S7::prop(store, "con")
print(DBI::dbGetQuery(con_verify, "SELECT COUNT(*) AS n_chunks FROM chunks"))

cat("\n--- Retrieval Check ---\n")
hits <- as_tibble(ragnar_retrieve(store, "airport tip rate JFK non-airport OLS model", top_k = 5))
print(
  hits |>
    select(any_of(c("source_type", "topic", "cohort", "visual_id", "text"))) |>
    mutate(text = str_trunc(text, 100))
)