# build_store.r: build the chat app's retrieval store (Part 2, step 1 of 2)
#
# Self-contained. Input: the knowledge-base file written by taxi-pipeline.rmd
# (pipeline_output/taxi_insights_kb.md). Output: a ragnar store (DuckDB file) that chat_app.r
# reads. It embeds the file's chunks with Gemini, then checks retrieval with a few test
# questions and prints the hit rate.
#
# Run from a terminal:
#   Rscript build_store.r
#
# Settings (environment variables):
#   TAXI_KB_FILE   knowledge-base file from taxi-pipeline.rmd (default pipeline_output/taxi_insights_kb.md)
#   TAXI_KB_STORE  store to write                         (default pipeline_output/taxi_insights.ragnar.duckdb)
#   GEMINI_API_KEY Gemini key, read from ~/.Renviron. GOOGLE_API_KEY is accepted. Never printed.
#
# Re-running is safe: if the store was already built from this exact file it does nothing;
# if the file changed it rebuilds. It only ever replaces a store it made itself.

say <- function(...) cat(format(Sys.time(), "[%H:%M:%S] [build_store] "), ..., "\n", sep = "", file = stderr())

# ---- 1. Packages, key, input ------------------------------------------------------------
pkgs <- c("ragnar", "DBI", "duckdb", "S7", "dplyr", "stringr", "tibble")
missing_pkgs <- pkgs[!vapply(pkgs, requireNamespace, logical(1), quietly = TRUE)]
if (length(missing_pkgs))
  stop("Install these packages first: ", paste(missing_pkgs, collapse = ", "), call. = FALSE)
suppressPackageStartupMessages({ library(ragnar); library(dplyr); library(stringr); library(tibble) })

if (!nzchar(Sys.getenv("GEMINI_API_KEY")) && nzchar(Sys.getenv("GOOGLE_API_KEY")))
  Sys.setenv(GEMINI_API_KEY = Sys.getenv("GOOGLE_API_KEY"))
if (!nzchar(Sys.getenv("GEMINI_API_KEY")))
  stop("Set GEMINI_API_KEY in ~/.Renviron, then restart R.", call. = FALSE)

kb_file <- Sys.getenv("TAXI_KB_FILE", "pipeline_output/taxi_insights_kb.md")
if (!file.exists(kb_file))
  stop("Knowledge-base file not found: ", kb_file,
       ". Knit taxi-pipeline.rmd first, or set TAXI_KB_FILE.", call. = FALSE)
kb_hash <- unname(tools::md5sum(kb_file))
say("input: ", normalizePath(kb_file), " (", length(readLines(kb_file, warn = FALSE)), " lines)")

# ---- 2. Store: skip if already built from this exact file, else build fresh ---------
store_path <- Sys.getenv("TAXI_KB_STORE", "pipeline_output/taxi_insights.ragnar.duckdb")
dir.create(dirname(store_path), showWarnings = FALSE, recursive = TRUE)
stamp_path <- paste0(store_path, ".kbhash")   # records which file the store came from
store_files <- c(store_path, paste0(store_path, ".wal"), stamp_path)

reuse <- file.exists(store_path) && file.exists(stamp_path) &&
  identical(readLines(stamp_path, warn = FALSE)[1], kb_hash)

if (!reuse) {
  if (file.exists(store_path)) {
    # only replace a store this script made (it has the stamp file next to it)
    if (!file.exists(stamp_path))
      stop("A file not made by build_store.r is already at ", store_path,
           ". Move it or choose another TAXI_KB_STORE.", call. = FALSE)
    say("knowledge-base file changed: rebuilding ", store_path)
    unlink(store_files)
  }

  # one chunk per heading; each chunk keeps its heading path as context
  ch <- markdown_chunk(read_as_markdown(kb_file), target_size = NULL, target_overlap = 0,
                       segment_by_heading_levels = c(1, 2, 3), context = TRUE, text = TRUE)
  chunks <- as_tibble(ch) |>
    mutate(context = coalesce(as.character(context), ""),
           clean   = str_squish(coalesce(as.character(text), ""))) |>
    filter(nzchar(clean)) |>
    mutate(text = paste0("[Scope: 2024 NYC Yellow Taxi | Payment: Credit Card]\n", clean)) |>
    select(context, text)
  say("building store from ", nrow(chunks), " chunks")

  writeLines("building", stamp_path)   # marks the store as ours even if the build stops midway
  build <- ragnar_store_create(
    location = store_path,
    embed = ragnar::embed_google_gemini(model = "gemini-embedding-001",
                                        task_type = "RETRIEVAL_DOCUMENT"),
    name = "nyc_taxi_knowledge", title = "2024 NYC Yellow Taxi Tipping Insights", version = 1)
  ragnar_store_insert(build, chunks)
  ragnar_store_build_index(build)

  # ---- 3. Retrieval check: does each question's top 4 chunks hold the expected fact? -----
  probes <- data.frame(
    question = c("How do airport tips compare to non-airport tips?",
                 "What RMSE and MAE does the Part 1 model reach?",
                 "Do longer trips tip a higher or lower percentage?",
                 "Can I compare YJ's RMSE with Part 1's?"),
    expect = c("Airport", "RMSE", "miles", "compare"))
  probes$hit_at_4 <- vapply(seq_len(nrow(probes)), function(i) {
    hits <- ragnar_retrieve(build, probes$question[i], top_k = 4)
    any(grepl(probes$expect[i], hits$text, ignore.case = TRUE))
  }, logical(1))
  say("retrieval check: ", sum(probes$hit_at_4), " of ", nrow(probes), " questions found their fact")
  if (!all(probes$hit_at_4))
    say("missed: ", paste(probes$question[!probes$hit_at_4], collapse = " | "))

  DBI::dbDisconnect(S7::prop(build, "con"), shutdown = TRUE)
  rm(build); invisible(gc())
  writeLines(kb_hash, stamp_path)
  say("store written: ", normalizePath(store_path))
  if (!all(probes$hit_at_4)) warning("Retrieval check missed a question; see the log above.", call. = FALSE)
} else {
  say("store ", store_path, " is already built from this file; nothing to do")
}

