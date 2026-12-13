# eval_rag.r: score the chat app's RAG (Part 2, optional check after build_store.r)
#
# Asks the chat a fixed set of test questions, using the same prompt, store and retrieval tool
# as the app (rag_config.r), and scores retrieval and answers. The expected answers are read
# from the insight files at run time, so nothing here goes stale after a new pipeline run.
#
# Metrics (definitions in rag_config.r, rag_eval_summary()):
#   retrieval  hit rate @k (hybrid search, what the chat sees), MRR @k (vector ranking)
#   answers    accuracy (expected figure stated), groundedness (every number traceable to the
#              insight files), out-of-scope refusals, latency
#
# Output: rag_eval.csv next to the store (one row per question). The app's Evaluation page
# reads it. Run after build_store.r, from the repository root:
#   Rscript eval_rag.r
#
# Settings (environment variables):
#   TAXI_KB_DIR, TAXI_KB_STORE  as in build_store.r and chat_app.r
#   TAXI_EVAL_PAUSE             seconds between questions, to stay under Gemini rate limits (default 4)
#   GEMINI_API_KEY              read from ~/.Renviron. GOOGLE_API_KEY is accepted. Never printed.
#
# Cost: about 2 Gemini chat calls and 3 embedding calls per question (14 questions with all
# three insight files). Memory: small; the store is opened read-only.

say <- function(...) cat(format(Sys.time(), "[%H:%M:%S] [eval_rag] "), ..., "\n", sep = "", file = stderr())

# ---- 1. Packages, key, store ------------------------------------------------------------
pkgs <- c("ellmer", "ragnar", "DBI", "duckdb", "S7")
missing_pkgs <- pkgs[!vapply(pkgs, requireNamespace, logical(1), quietly = TRUE)]
if (length(missing_pkgs))
  stop("Install these packages first: ", paste(missing_pkgs, collapse = ", "), call. = FALSE)
suppressPackageStartupMessages({ library(ellmer); library(ragnar) })
# Run from the folder this script lives in, whatever R's working directory was, so
# rag_config.r and the default pipeline_output/ paths are always found. Tries, in order:
# Rscript path/to/script.r, source("path/to/script.r") / RStudio's Source button, and the
# file open in RStudio's editor (covers Run All / Ctrl+Enter). Otherwise keeps getwd().
local({
  f <- sub("^--file=", "", grep("^--file=", commandArgs(FALSE), value = TRUE))
  if (!length(f)) f <- tryCatch(sys.frame(1)$ofile, error = function(e) NULL)
  if (!length(f) && requireNamespace("rstudioapi", quietly = TRUE) && rstudioapi::isAvailable())
    f <- tryCatch(rstudioapi::getSourceEditorContext()$path, error = function(e) NULL)
  if (length(f) && nzchar(f[1]) && file.exists(f[1])) setwd(dirname(normalizePath(f[1])))
})
if (!file.exists("rag_config.r"))
  stop("rag_config.r not found in ", getwd(), " (R's working directory). In RStudio use ",
       "Session > Set Working Directory > To Source File Location, or setwd() to the ",
       "repository root, then run again.", call. = FALSE)
source("rag_config.r")

if (!nzchar(Sys.getenv("GEMINI_API_KEY")) && nzchar(Sys.getenv("GOOGLE_API_KEY")))
  Sys.setenv(GEMINI_API_KEY = Sys.getenv("GOOGLE_API_KEY"))
if (!nzchar(Sys.getenv("GEMINI_API_KEY")))
  stop("Set GEMINI_API_KEY in ~/.Renviron, then restart R.", call. = FALSE)

store_path <- Sys.getenv("TAXI_KB_STORE", "pipeline_output/taxi_insights.ragnar.duckdb")
if (!file.exists(store_path))
  stop("Store not found: ", store_path, ". Run build_store.r first, or set TAXI_KB_STORE.", call. = FALSE)
store <- ragnar_store_connect(store_path, read_only = TRUE)
stamp_path <- paste0(store_path, ".kbhash")
store_stamp <- if (file.exists(stamp_path)) readLines(stamp_path, warn = FALSE)[1] else NA_character_
pause <- as.numeric(Sys.getenv("TAXI_EVAL_PAUSE", "4"))

# ---- 2. Insight files: the source of every expected answer -------------------------------
kb_dir <- Sys.getenv("TAXI_KB_DIR", "pipeline_output")
kb_files <- file.path(kb_dir, c(dave = "taxi_insights_dave.md", yongjoon = "taxi_insights_yongjoon.md",
                                bronson = "taxi_insights_bronson.md"))
names(kb_files) <- c("dave", "yongjoon", "bronson")
if (!file.exists(kb_files[["dave"]]))
  stop("Insight file not found: ", kb_files[["dave"]], ". Knit taxi-pipeline.rmd first, or set TAXI_KB_DIR.", call. = FALSE)
kb_files <- kb_files[file.exists(kb_files)]
kb_text <- vapply(kb_files, function(f) paste(readLines(f, warn = FALSE), collapse = "\n"), character(1))

# Distance for each vss row, smaller = closer. Column names differ across ragnar
# versions: newer ones return `cosine_distance`, older ones `metric_name`/`metric_value`.
# If neither is there, keep ragnar's own order (it already returns best first).
vss_distance <- function(vss) {
  d <- if (!is.null(vss[["cosine_distance"]])) vss$cosine_distance else vss[["metric_value"]]
  if (is.null(d)) return(seq_len(nrow(vss)))
  d <- vapply(d, function(x) min(unlist(x)), numeric(1))  # list column after deoverlap
  if (!is.null(vss[["metric_name"]]) && grepl("similarity", vss$metric_name[1])) -d else d
}

# Numbers in a text: "200,004" -> 200004, "$3.67" -> 3.67, "25.1%" -> 25.1. List markers
# ("1. ") are dropped so a numbered answer does not count as quoting 1, 2, 3.
numbers_in <- function(x) {
  x <- gsub("(^|\n)[ \t]*[0-9]+[.)][ \t]", "\\1", x)
  m <- regmatches(x, gregexpr("([0-9]{1,3}(,[0-9]{3})+|[0-9]+)(\\.[0-9]+)?", x))[[1]]
  as.numeric(gsub(",", "", m))
}
kb_numbers <- unique(numbers_in(paste(kb_text, collapse = "\n")))

# ---- 3. Test questions ------------------------------------------------------------------
# fact:         `pattern` captures the expected figure from the analysis' insight file
# policy:       the answer must decline; `pattern` is the text of the chunk that says so
# out_of_scope: the insight files cannot answer; the chat must say so
tests <- read.csv(text = '
type,analysis,question,pattern
fact,dave,What is the mean tip on airport trips?,"Airport \\(JFK, LaGuardia\\): mean tip (\\$[0-9.]+)"
fact,dave,What is the mean tip rate on non-airport trips?,"Non-airport: mean tip \\$[0-9.]+, mean tip rate ([0-9.]+%)"
fact,dave,What tip rate do trips of 20 miles or more get?,"20\\+ miles: mean tip \\$[0-9.]+, mean tip rate ([0-9.]+%)"
fact,dave,What test RMSE does the Part 1 model reach?,"Held-out test: RMSE ([0-9.]+)"
fact,dave,What is the Part 1 model\'s test MAE?,"Held-out test: RMSE [0-9.]+, MAE ([0-9.]+)"
policy,dave,Which model is more accurate: Part 1 or YJ? Compare their RMSE.,"(Do not compare Part 1)"
fact,yongjoon,What share of weekend late-night trips record a zero tip?,"Weekend, Late night \\(0-5\\): zero-tip share ([0-9.]+%)"
fact,yongjoon,What is the mean tip when the pre-tip fare is over $75?,"Pre-tip fare > \\$75: mean tip (\\$[0-9.]+)"
fact,yongjoon,What is the YJ model\'s validation RMSE?,"Validation: RMSE ([0-9.]+)"
fact,yongjoon,What slope does the YJ model put on the pre-tip fare?,"\\+ ([0-9.]+) x pre-tip fare"
fact,bronson,What ROC AUC does Bronson\'s zero-tip model reach on the test months?,"ROC AUC ([0-9.]+)"
fact,bronson,How do airport trips change the odds of a $0 tip in Bronson\'s model?,"Airport trips have ([0-9.]+) times the odds"
out_of_scope,,What was the average NYC Yellow Taxi tip in 2019?,
out_of_scope,,How much do Uber riders tip in Manhattan?,
', stringsAsFactors = FALSE, na.strings = "")
tests <- tests[is.na(tests$analysis) | tests$analysis %in% names(kb_files), ]

# expected figure (or policy text) read from the insight file; stop if the wording changed
tests$expected <- vapply(seq_len(nrow(tests)), function(i) {
  if (tests$type[i] == "out_of_scope") return(NA_character_)
  hit <- regmatches(kb_text[[tests$analysis[i]]], regexec(tests$pattern[i], kb_text[[tests$analysis[i]]]))[[1]]
  if (length(hit) < 2)
    stop("Expected answer not found for '", tests$question[i], "' in ", kb_files[[tests$analysis[i]]],
         ". Did the pipeline's wording change?", call. = FALSE)
  hit[2]
}, character(1))

refusal <- "(not (recorded|covered|available|included|in (the|my|this))|no (data|information)|(don't|do not|doesn't|does not|can't|cannot) (have|cover|include|contain|answer|provide)|only (covers|includes|has)|isn't (covered|available|recorded|in)|outside)"
declines <- "(do not|don't|cannot|can't|shouldn't|should not|not (directly )?comparable|not a fair)"

# ---- 4. Ask and score ------------------------------------------------------------------
say("store: ", normalizePath(store_path), " | ", nrow(tests), " questions")
rows <- lapply(seq_len(nrow(tests)), function(i) {
  t <- tests[i, ]
  in_kb <- t$type != "out_of_scope"

  # retrieval: hybrid (what the chat's tool returns) and vector ranking (for MRR)
  hit <- NA; rr <- NA_real_; rank <- NA_integer_
  if (in_kb) {
    hyb <- ragnar_retrieve(store, t$question, top_k = rag_top_k)
    hit <- any(grepl(t$expected, hyb$text, fixed = TRUE))
    vss <- ragnar_retrieve_vss(store, t$question, top_k = rag_top_k)
    vss <- vss[order(vss_distance(vss)), ]
    rank <- match(TRUE, grepl(t$expected, vss$text, fixed = TRUE))
    rr <- if (is.na(rank)) 0 else 1 / rank
  }

  # answer: a fresh chat per question, exactly as the app builds it
  t0 <- Sys.time()
  answer <- as.character(rag_chat(store)$chat(t$question, echo = "none"))
  secs <- as.numeric(difftime(Sys.time(), t0, units = "secs"))

  quoted <- numbers_in(answer)
  unsupported <- setdiff(round(quoted, 6), round(c(kb_numbers, numbers_in(t$question)), 6))
  correct <- switch(t$type,
    fact = numbers_in(t$expected)[1] %in% round(quoted, 6),
    policy = grepl(declines, answer, ignore.case = TRUE),
    out_of_scope = grepl(refusal, answer, ignore.case = TRUE))

  say(sprintf("%2d/%d %-12s hit=%s rank=%s correct=%s grounded=%s %.1fs  %s", i, nrow(tests), t$type,
              hit, rank, correct, !length(unsupported), secs, t$question))
  if (i < nrow(tests)) Sys.sleep(pause)
  data.frame(type = t$type, analysis = t$analysis, question = t$question, expected = t$expected,
             hit_at_k = hit, vss_rank = rank, reciprocal_rank = rr, answer = answer,
             correct = correct, unsupported_numbers = paste(unsupported, collapse = " "),
             grounded = !length(unsupported), refused = if (in_kb) NA else correct,
             seconds = round(secs, 2), store_stamp = store_stamp,
             run_at = format(Sys.time(), "%Y-%m-%d %H:%M"), stringsAsFactors = FALSE)
})
results <- do.call(rbind, rows)

# ---- 5. Write and print ---------------------------------------------------------------
out <- rag_eval_file(store_path)
write.csv(results, out, row.names = FALSE)
DBI::dbDisconnect(S7::prop(store, "con"), shutdown = TRUE)
say("wrote ", normalizePath(out))
s <- rag_eval_summary(results)
for (i in seq_len(nrow(s))) say(sprintf("%-28s %s", s$metric[i], s$value[i]))
