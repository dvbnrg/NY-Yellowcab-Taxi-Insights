# DS 6306 - Shiny + shinychat + ellmer app for taxi tip analysis

library(shiny)
library(bslib)
library(shinychat)
library(ellmer)
# library(ragnar) # uncomment if using Option B

kb_path <- "Insights_and_Diagnostics.md"
kb_text <- if (file.exists(kb_path)) {
  paste(readLines(kb_path, warn = FALSE), collapse = "\n")
} else {
  "No project summary file found yet. Answer only using explicitly provided context and state when details are missing."
}

base_prompt <- paste(
  "You are a concise data science assistant for the DS 6306 NYC Yellow Taxi credit-card tip project.",
  "Answer strictly from the project summary and retrieved context. If a detail is not covered, say so clearly.",
  "\n--- PROJECT SUMMARY ---\n",
  kb_text
)

ui <- bslib::page_fillable(
  theme = bslib::bs_theme(version = 5),
  title = "DS 6306 - Taxi Tip Analysis",
  bslib::layout_columns(
    col_widths = c(7, 5),
    bslib::card(
      bslib::card_header("Insights & Model Summary"),
      # Place your plotOutput(...) and model card UI here
      p("Add insight plots (airport vs. non-airport, distance bins) and final non-airport linear model metrics here.")
    ),
    bslib::card(
      bslib::card_header("Project Q&A"),
      chat_ui("chat", greeting = "Ask me about the 2024 taxi tip EDA, insights, or linear model.")
    )
  )
)

server <- function(input, output, session) {
  client <- chat_openai(system_prompt = base_prompt)

  # Option B: ragnar store (uncomment when project_kb.duckdb is built)
  # db_path <- "project_kb.duckdb"
  # if (file.exists(db_path)) {
  #   store <- ragnar_store_connect(db_path)
  #   ragnar_register_tool_retrieve(client, store)
  #   session$onSessionEnded(function() {
  #     try(DBI::dbDisconnect(store@con, shutdown = TRUE), silent = TRUE)
  #   })
  # }

  observeEvent(input$chat_input, {
    tryCatch(
      {
        stream <- client$stream_async(input$chat_input)
        chat_append("chat", stream)
      },
      error = function(e) {
        chat_append("chat", paste0("Error generating response: ", conditionMessage(e)))
      }
    )
  })
}

shinyApp(ui, server)