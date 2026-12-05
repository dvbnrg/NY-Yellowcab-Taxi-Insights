library(ragnar)
library(dplyr)
library(stringr)
library(tibble)

safe_run <- function(title, expr) {
  cat("\n==============================\n")
  cat(title, "\n")
  cat("==============================\n")
  tryCatch(
    expr,
    error = function(e) {
      cat("ERROR:", conditionMessage(e), "\n")
      NULL
    }
  )
}

inspect_file <- function(path, is_pptx = FALSE) {
  safe_run(paste("FILE:", path), {
    cat("Exists:", file.exists(path), "| Size (bytes):", file.size(path), "\n")
    if (!file.exists(path)) return(invisible(NULL))
    
    md <- read_as_markdown(path)
    raw_str <- paste(as.character(md), collapse = "\n")
    cat("Markdown character length:", nchar(raw_str), "\n")
    cat("First 300 chars:\n", str_trunc(raw_str, 300), "\n")
    
    if (is_pptx) {
      raw_str <- str_replace_all(raw_str, "<!--\\s*Slide number:\\s*(\\d+)\\s*-->", "\n## Slide \\1\n")
      md <- MarkdownDocument(raw_str, origin = path)
    }
    
    ch <- markdown_chunk(
      md,
      target_size = NULL,
      target_overlap = 0,
      segment_by_heading_levels = c(1, 2, 3),
      context = TRUE
    )
    
    tbl <- as_tibble(ch)
    cat("Chunk tibble class:", paste(class(tbl), collapse = ", "), "| Rows:", nrow(tbl), "\n")
    cat("Chunk columns:", paste(names(tbl), collapse = ", "), "\n")
    
    if (nrow(tbl) > 0) {
      has_start <- all(c("start", "end") %in% names(tbl))
      has_text  <- "text" %in% names(tbl)
      has_ctx   <- "context" %in% names(tbl)
      
      preview <- tbl |>
        mutate(
          ctx_val = if (has_ctx) coalesce(as.character(context), "<NA>") else "<NO_COL>",
          txt_col_val = if (has_text) coalesce(as.character(text), "<NA>") else "<NO_COL>",
          slice_val = if (has_start) substring(raw_str, start, end) else "<NO_START_END>"
        ) |>
        transmute(
          row = row_number(),
          ctx = str_trunc(str_squish(ctx_val), 45),
          txt_col = str_trunc(str_squish(txt_col_val), 60),
          sub_slice = str_trunc(str_squish(slice_val), 60)
        )
      
      print(preview, n = Inf)
    }
  })
}

inspect_file("Insights_and_Diagnostics.md", is_pptx = FALSE)
inspect_file("DS6306_NYC_Taxi_Final_Presentation.pptx", is_pptx = TRUE)

safe_run("STORED CHUNKS IN DUCKDB", {
  st <- ragnar_store_connect("nyc_taxi_insights.ragnar.duckdb", read_only = TRUE)
  # Pull chunks via ragnar_retrieve with a broad single-word query
  hits <- ragnar_retrieve(st, text = "tip", top_k = 20)
  hits_tbl <- as_tibble(hits)
  cat("Retrieved rows for 'tip' (top_k = 20):", nrow(hits_tbl), "\n")
  if (nrow(hits_tbl) > 0) {
    print(
      hits_tbl |>
        select(any_of(c("source_type", "topic", "cohort", "visual_id", "text"))) |>
        mutate(text = str_trunc(str_squish(as.character(text)), 80)),
      n = Inf
    )
  }
})