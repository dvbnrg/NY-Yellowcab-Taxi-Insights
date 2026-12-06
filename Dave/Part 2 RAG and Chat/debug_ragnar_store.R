library(ragnar)
library(dplyr)
library(stringr)
library(tibble)

run_step <- function(label, expr) {
  cat("\n---", label, "---\n")
  out <- tryCatch(
    expr,
    error = function(e) {
      cat("ERROR:", conditionMessage(e), "\n")
      cat("CALL: ", paste(deparse(conditionCall(e)), collapse = " "), "\n")
      NULL
    }
  )
  out
}

run_step("1. Environment & Files", {
  print(tibble(
    wd = getwd(),
    has_gemini_key = nzchar(Sys.getenv("GEMINI_API_KEY")),
    has_google_key = nzchar(Sys.getenv("GOOGLE_API_KEY")),
    md_exists = file.exists("Insights_and_Diagnostics.md"),
    pptx_exists = file.exists("DS6306_NYC_Taxi_Final_Presentation.pptx"),
    store_exists = file.exists("nyc_taxi_insights.ragnar.duckdb"),
    wal_exists = file.exists("nyc_taxi_insights.ragnar.duckdb.wal")
  ))
})

store <- run_step("2. Connect to RagnarStore", {
  st <- ragnar_store_connect("nyc_taxi_insights.ragnar.duckdb")
  print(st)
  st
})

if (!is.null(store)) {
  queries <- c(
    "airport tip amount tip rate JFK LGA",
    "OLS prediction model RMSE MAE R-squared non-airport",
    "multicollinearity GVIF residuals Q-Q plot"
  )
  
  for (q in queries) {
    run_step(paste("3a. ragnar_retrieve_vss |", q), {
      res <- ragnar_retrieve_vss(store, q, top_k = 3)
      print(res |> mutate(text = str_trunc(as.character(text), 90)))
      res
    })
    
    run_step(paste("3b. ragnar_retrieve_bm25 |", q), {
      res <- ragnar_retrieve_bm25(store, q, top_k = 3)
      print(res |> mutate(text = str_trunc(as.character(text), 90)))
      res
    })
    
    run_step(paste("3c. ragnar_retrieve (hybrid) |", q), {
      res <- ragnar_retrieve(store, q, top_k = 3)
      print(res |> mutate(text = str_trunc(as.character(text), 90)))
      res
    })
  }
}

run_step("4. Dry-Run Chunking Preview", {
  preview_one <- function(path, is_pptx = FALSE) {
    if (!file.exists(path)) {
      return(tibble(file = path, status = "MISSING", chunks = 0L))
    }
    md <- read_as_markdown(path)
    if (is_pptx) {
      txt <- str_replace_all(as.character(md), "<!--\\s*Slide number:\\s*(\\d+)\\s*-->", "\n## Slide \\1\n")
      md <- MarkdownDocument(txt, origin = path)
    }
    ch <- as_tibble(markdown_chunk(
      md,
      target_size = NULL,
      target_overlap = 0,
      segment_by_heading_levels = c(1, 2, 3),
      context = TRUE,
      text = TRUE
    ))
    txt_col <- if ("text" %in% names(ch)) as.character(ch$text) else rep("", nrow(ch))
    kept <- ch[str_squish(txt_col) != "" & !str_detect(str_squish(txt_col), "^#{1,3}\\s+[^\\n]+$"), , drop = FALSE]
    tibble(file = path, status = "OK", chunks = nrow(kept))
  }
  
  print(bind_rows(
    preview_one("Insights_and_Diagnostics.md", is_pptx = FALSE),
    preview_one("DS6306_NYC_Taxi_Final_Presentation.pptx", is_pptx = TRUE)
  ))
})