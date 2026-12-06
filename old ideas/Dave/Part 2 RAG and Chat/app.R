library(shiny)
library(bslib)
library(shinychat)
library(ellmer)
library(ragnar)
library(DBI)
library(duckdb)

# Ensure GEMINI_API_KEY is available
if (!nzchar(Sys.getenv("GEMINI_API_KEY")) && nzchar(Sys.getenv("GOOGLE_API_KEY"))) {
  Sys.setenv(GEMINI_API_KEY = Sys.getenv("GOOGLE_API_KEY"))
}
stopifnot("Set GEMINI_API_KEY in ~/.Renviron before launching." = nzchar(Sys.getenv("GEMINI_API_KEY")))

store_path <- "nyc_taxi_insights.ragnar.duckdb"
stopifnot("Run rebuild_and_verify_store.R first to generate the DuckDB store." = file.exists(store_path))

# Release any cached DuckDB instance or open connection before opening read-only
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

release_duckdb_instance(store_path)

store <- ragnar_store_connect(store_path, read_only = TRUE)
onStop(function() {
  con_obj <- tryCatch(S7::prop(store, "con"), error = function(e) NULL)
  if (!is.null(con_obj)) {
    try(DBI::dbDisconnect(con_obj, shutdown = TRUE), silent = TRUE)
  }
})

system_prompt <- "
You are an analytical assistant for the 2024 NYC Yellow Taxi Credit-Card Tipping study.
Always query the knowledge store tool before answering questions about tipping behavior,
model performance, or regression diagnostics, then write a clear, conversational response
directly to the user—never output raw chunk headers, metadata tags, or diagnostic dumps.

Follow these strict domain rules:
1. Cohort Boundaries: Whenever you cite the OLS prediction model, its formula, R-squared (0.465),
   RMSE (1.974), MAE (1.172), or diagnostics (VIF, residuals, Q-Q plot), explicitly note that
   the model applies ONLY to non-airport credit-card trips with tips capped at $25.
   If asked to predict or apply the OLS model to JFK or LGA airport trips, explain clearly that
   airport trips are excluded from the model.
2. Dollar Amount vs. Tip Rate: Whenever discussing airport tipping or trip distance, always report
   BOTH the dollar tip amount AND the percentage tip rate (tip / fare) so the distinction between
   higher dollar tips and lower percentage rates is clear.
3. Empty Tool Results: If a retrieval tool call returns no new excerpts, answer using the excerpts
   already retrieved earlier in this conversation rather than claiming the facts are missing.
4. Grounding & Tone: Synthesize exact statistics from the retrieved chunks into concise, natural
   prose or short bullet points. If a user asks about a data slice or metric not covered in the
   knowledge store, state that clearly in plain language.
"

welcome_greeting <- chat_greeting(
  "## 2024 NYC Yellow Taxi Tipping Q&A
Ask about airport vs. non-airport tipping, trip distance effects, OLS model performance, or regression diagnostics.

* How do airport trips compare to non-airport trips in tip amount and tip rate?
* What does the OLS model predict for a 22-mile JFK trip?
* Is multicollinearity a problem in the final regression model?
* Why do longer trips have higher dollar tips but lower tip percentages?",
  persistent = TRUE
)

ui <- page_chat(
  title = "NYC Yellow Taxi Tipping & OLS Diagnostics",
  id = "chat",
  theme = bs_theme(version = 5, preset = "shiny")
)

server <- function(input, output, session) {
  client <- chat_google_gemini(
    system_prompt = system_prompt
  )
  
  ragnar_register_tool_retrieve(
    chat = client,
    store = store,
    store_description = paste(
      "2024 NYC Yellow Taxi tipping insights, OLS regression specifications,",
      "held-out accuracy metrics, and residual/VIF diagnostics from the final report and presentation."
    ),
    top_k = 4
  )
  
  chat_server(
    id = "chat",
    client = client,
    greeting = welcome_greeting
  )
}

shinyApp(ui, server)