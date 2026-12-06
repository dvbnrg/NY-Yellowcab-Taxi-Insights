# chat_app.R: NYC Yellow Taxi tips chat app (Part 2, step 2 of 2)
#
# Self-contained. Input: the retrieval store written by build_store.R. It only reads the
# store; it never builds or changes it.
#
# Run from a terminal:
#   Rscript -e 'shiny::runApp("chat_app.R")'
#
# Settings (environment variables):
#   TAXI_KB_STORE  store from build_store.R (default pipeline_output/taxi_insights.ragnar.duckdb)
#   GEMINI_API_KEY Gemini key, read from ~/.Renviron. GOOGLE_API_KEY is accepted. Never printed.

say <- function(...) cat(format(Sys.time(), "[%H:%M:%S] [chat_app] "), ..., "\n", sep = "", file = stderr())

pkgs <- c("shiny", "bslib", "shinychat", "ellmer", "ragnar", "DBI", "duckdb", "S7")
missing_pkgs <- pkgs[!vapply(pkgs, requireNamespace, logical(1), quietly = TRUE)]
if (length(missing_pkgs))
  stop("Install these packages first: ", paste(missing_pkgs, collapse = ", "), call. = FALSE)
suppressPackageStartupMessages({
  library(shiny); library(bslib); library(shinychat); library(ellmer); library(ragnar)
})

if (!nzchar(Sys.getenv("GEMINI_API_KEY")) && nzchar(Sys.getenv("GOOGLE_API_KEY")))
  Sys.setenv(GEMINI_API_KEY = Sys.getenv("GOOGLE_API_KEY"))
if (!nzchar(Sys.getenv("GEMINI_API_KEY")))
  stop("Set GEMINI_API_KEY in ~/.Renviron, then restart R.", call. = FALSE)

store_path <- Sys.getenv("TAXI_KB_STORE", "pipeline_output/taxi_insights.ragnar.duckdb")
if (!file.exists(store_path))
  stop("Store not found: ", store_path, ". Run build_store.R first, or set TAXI_KB_STORE.",
       call. = FALSE)
store <- ragnar_store_connect(store_path, read_only = TRUE)
say("store: ", normalizePath(store_path))

onStop(function() {
  con <- tryCatch(S7::prop(store, "con"), error = function(e) NULL)
  if (!is.null(con)) try(DBI::dbDisconnect(con, shutdown = TRUE), silent = TRUE)
})

# ---- Chat ------------------------------------------------------------------------------------
# No numbers are written here: every figure must come from the retrieved text, so the app
# always matches the latest pipeline run.
system_prompt <- "
You are an analytical assistant for the 2024 NYC Yellow Taxi credit-card tipping study.
Always search the knowledge store before answering a question about tipping, the models or
their diagnostics. Answer in clear, conversational prose or short bullets. Never show raw
chunk text, scope tags or metadata.

Rules:
1. Numbers: quote only figures found in the retrieved text. If the store does not cover a
   question, say so plainly. Do not estimate or invent figures.
2. Scope: the data covers credit-card trips only, because cash tips are not recorded. A
   recorded zero tip does not rule out a cash tip.
3. Part 1 model: it covers non-airport pickups only, with training tips capped at $25. If asked
   to apply it to JFK or LaGuardia trips, explain that airport trips are excluded.
4. YJ model: it covers trips with a pre-tip fare of $20 or less, and has no independent
   holdout yet.
5. Never compare Part 1's RMSE or MAE with YJ's. They cover different trips and different
   splits. If asked which model is better, explain this.
6. Airport and distance questions: report both the dollar tip and the tip rate (tip / fare).
7. If a search returns nothing new, use what was retrieved earlier in this conversation.
"

greeting <- chat_greeting(
  "## 2024 NYC Yellow Taxi tipping Q&A
Ask about airport vs non-airport tipping, trip distance, fare level, time of day, or the two
prediction models and their diagnostics.

* How do airport trips compare with other trips, in dollars and as a tip rate?
* Do longer trips tip a higher or lower percentage?
* How accurate is the Part 1 model, and what does it cover?
* Can I compare the Part 1 and YJ models' RMSE?",
  persistent = TRUE)

ui <- page_chat(
  title = "NYC Yellow Taxi tipping, 2024",
  id = "chat",
  theme = bs_theme(version = 5, preset = "shiny"))

server <- function(input, output, session) {
  client <- chat_google_gemini(system_prompt = system_prompt)
  ragnar_register_tool_retrieve(
    chat = client, store = store, top_k = 4,
    store_description = paste(
      "Findings from the 2024 NYC Yellow Taxi tipping pipeline: airport, distance, fare and",
      "time-of-day tipping; Part 1 and YJ prediction models, accuracy and diagnostics."))
  chat_server(id = "chat", client = client, greeting = greeting)
}

shinyApp(ui, server)
