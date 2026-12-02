# packages: shiny, bslib, shinychat, ellmer, ragnar (optional)
library(shinychat)
library(ellmer)

ui <- bslib::page_fillable(
  # your insight plots + model card here
  chat_ui("chat", greeting = "Ask me about the taxi tip analysis")
)

server <- function(input, output, session) {
  # Option A: simple grounded prompt
  client <- chat_openai(
    system_prompt = paste(
      "You answer only from this project summary:\n",
      readLines("Insights_and_Diagnostics.md"),
      collapse = "\n"
    )
  )
  
  # Option B: ragnar store (more robust)
  # store <- ragnar_store_connect("project_kb.duckdb")
  # ragnar_register_tool_retrieve(client, store)
  
  chat_server("chat", client)
}