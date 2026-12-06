library(ragnar)
library(dplyr)
library(stringr)
library(tibble)

check_file <- function(path, is_pptx = FALSE) {
  md_doc <- read_as_markdown(path)
  raw_md <- paste(as.character(md_doc), collapse = "\n")
  
  if (is_pptx) {
    raw_md <- str_replace_all(raw_md, "<!--\\s*Slide number:\\s*(\\d+)\\s*-->", "\n## Slide \\1\n")
    md_doc <- MarkdownDocument(raw_md, origin = path)
  }
  
  ch <- as_tibble(markdown_chunk(
    md_doc,
    target_size = NULL,
    target_overlap = 0,
    segment_by_heading_levels = c(1, 2, 3),
    context = TRUE,
    text = TRUE
  ))
  
  df <- ch |>
    mutate(
      from_col   = str_squish(coalesce(as.character(text), "")),
      from_slice = str_squish(coalesce(substring(raw_md, start, end), "")),
      best_text  = if_else(nzchar(from_col), from_col, from_slice),
      is_heading = str_detect(best_text, "^#{1,3}\\s+[^\\n]+$")
    )
  
  cat("\n===", path, "===\n")
  cat("raw chunks:      ", nrow(df), "\n")
  cat("nzchar from_col: ", sum(nzchar(df$from_col)), "\n")
  cat("nzchar from_slice:", sum(nzchar(df$from_slice)), "\n")
  cat("heading-only:    ", sum(df$is_heading), "\n")
  print(df |> select(start, end, is_heading, best_text) |> mutate(best_text = str_trunc(best_text, 70)), n = Inf)
}

check_file("Insights_and_Diagnostics.md", is_pptx = FALSE)
check_file("DS6306_NYC_Taxi_Final_Presentation.pptx", is_pptx = TRUE)