# chat_app.r: NYC Yellow Taxi tips app (Part 2, step 2 of 2)
#
# Self-contained. Home page: the RAG chat over the store written by build_store.r. Extra pages
# (merged from YJ's Shiny dashboard): tipping insights charts, a tip estimator, model results
# and the knowledge base itself. Every figure on those pages is read from the insight files
# written by taxi-pipeline.rmd (one per analysis: Dave, Yongjoon, Bronson), so the pages and
# the chat always show the same run. The Evaluation page shows the RAG scores written by
# eval_rag.r. The chat's prompt and retrieval settings are in rag_config.r (shared with eval_rag.r).
# The app only reads the store and the files; it never builds or changes them.
#
# Run from a terminal, in the repository root:
#   Rscript -e 'shiny::runApp("chat_app.r")'
#
# Settings (environment variables):
#   TAXI_KB_DIR    folder holding the insight files (default pipeline_output)
#   TAXI_KB_STORE  store from build_store.r (default pipeline_output/taxi_insights.ragnar.duckdb)
#   GEMINI_API_KEY Gemini key, read from ~/.Renviron. GOOGLE_API_KEY is accepted. Never printed.

say <- function(...) cat(format(Sys.time(), "[%H:%M:%S] [chat_app] "), ..., "\n", sep = "", file = stderr())

pkgs <- c("shiny", "bslib", "shinychat", "ellmer", "ragnar", "DBI", "duckdb", "S7", "ggplot2")
missing_pkgs <- pkgs[!vapply(pkgs, requireNamespace, logical(1), quietly = TRUE)]
if (length(missing_pkgs))
  stop("Install these packages first: ", paste(missing_pkgs, collapse = ", "), call. = FALSE)
suppressPackageStartupMessages({
  library(shiny); library(bslib); library(shinychat); library(ellmer); library(ragnar); library(ggplot2)
})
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
source("rag_config.r")   # system prompt, retrieval settings, rag_chat()

if (!nzchar(Sys.getenv("GEMINI_API_KEY")) && nzchar(Sys.getenv("GOOGLE_API_KEY")))
  Sys.setenv(GEMINI_API_KEY = Sys.getenv("GOOGLE_API_KEY"))
if (!nzchar(Sys.getenv("GEMINI_API_KEY")))
  stop("Set GEMINI_API_KEY in ~/.Renviron, then restart R.", call. = FALSE)

store_path <- Sys.getenv("TAXI_KB_STORE", "pipeline_output/taxi_insights.ragnar.duckdb")
if (!file.exists(store_path))
  stop("Store not found: ", store_path, ". Run build_store.r first, or set TAXI_KB_STORE.",
       call. = FALSE)
store <- ragnar_store_connect(store_path, read_only = TRUE)
say("store: ", normalizePath(store_path))

onStop(function() {
  con <- tryCatch(S7::prop(store, "con"), error = function(e) NULL)
  if (!is.null(con)) try(DBI::dbDisconnect(con, shutdown = TRUE), silent = TRUE)
})

# ---- Knowledge base: the dashboard pages' only data source ----------------------------------
# one insight file per analysis; Dave's is required, the others are used when present
kb_dir <- Sys.getenv("TAXI_KB_DIR", "pipeline_output")
kb_files <- file.path(kb_dir, c("taxi_insights_dave.md", "taxi_insights_yongjoon.md",
                                "taxi_insights_bronson.md"))
if (!file.exists(kb_files[1]))
  stop("Insight file not found: ", kb_files[1], ". Knit taxi-pipeline.rmd first, or set TAXI_KB_DIR.",
       call. = FALSE)
kb_files <- kb_files[file.exists(kb_files)]
kb <- unlist(lapply(kb_files, function(f) c(readLines(f, warn = FALSE), "")))
say("knowledge base: ", paste(normalizePath(kb_files), collapse = ", "))

# build_store.r stamps the store with a fingerprint of the files it was built from
kb_hash <- paste(basename(kb_files), unname(tools::md5sum(kb_files)), sep = ":", collapse = ";")
stamp <- paste0(store_path, ".kbhash")
store_stamp <- if (file.exists(stamp)) readLines(stamp, warn = FALSE)[1] else NA_character_
if (!identical(store_stamp, kb_hash))
  say("WARNING: the store was not built from these insight files. Re-run build_store.r ",
      "so the chat and the dashboard pages show the same numbers.")

# Lines of one "## title" section (bullets and text, no blank lines)
kb_section <- function(title) {
  start <- match(paste("##", title), kb)
  if (is.na(start))
    stop("Section '", title, "' is missing from the insight files in ", kb_dir,
         ". Re-knit taxi-pipeline.rmd with the YJ part enabled.", call. = FALSE)
  # a section ends at the next heading, including the next file's "# " title
  end <- c(which(grepl("^#{1,2} ", kb) & seq_along(kb) > start), length(kb) + 1)[1] - 1
  out <- kb[(start + 1):end]
  out[nzchar(out)]
}

# Parse bullets of one section into a data frame: one column per regex capture group.
# Stops (rather than showing an empty chart) if the pipeline's wording changed.
kb_table <- function(title, pattern, cols) {
  lines <- kb_section(title)
  m <- regmatches(lines, regexec(pattern, lines))
  m <- do.call(rbind, m[lengths(m) > 0])
  if (is.null(m)) stop("No rows matched in section '", title, "' of the insight files", call. = FALSE)
  d <- as.data.frame(m[, -1, drop = FALSE], stringsAsFactors = FALSE)
  setNames(d, cols)
}
kb_value <- function(title, pattern) {
  lines <- kb_section(title)
  hit <- regmatches(lines, regexec(pattern, lines))
  hit <- hit[lengths(hit) > 0]
  if (!length(hit)) stop("Value not found in section '", title, "' of the insight files", call. = FALSE)
  hit[[1]][-1]
}
num <- function(x) {   # "$1,234.50" / "12.5%" / "1.141." (end of sentence) -> number
  v <- suppressWarnings(as.numeric(gsub("[$,%]|\\.$", "", x)))
  if (anyNA(v)) stop("Could not read a number from: ", paste(x[is.na(v)], collapse = ", "), call. = FALSE)
  v
}

airport <- kb_table("Airport vs non-airport tipping",
  "^- (Non-airport|Airport)[^:]*: mean tip \\$([0-9.]+), mean tip rate ([0-9.]+)% \\(([0-9,]+) trips\\)",
  c("group", "tip", "rate", "n"))
distance <- kb_table("Trip distance and tipping",
  "^- ([0-9+-]+) miles: mean tip \\$([0-9.]+), mean tip rate ([0-9.]+)%",
  c("group", "tip", "rate"))
fare <- kb_table("Fare level and tipping (YJ, weighted)",
  "^- Pre-tip fare (.+): mean tip \\$([0-9.]+), weighted tip rate ([0-9.]+)%, zero tips ([0-9.]+)%",
  c("group", "tip", "rate", "zero"))
timing <- kb_table("Time of day and zero tips (YJ, weighted)",
  "^- (Weekday|Weekend), (.+) \\([0-9-]+\\): zero-tip share ([0-9.]+)%, mean tip \\$([0-9.]+)",
  c("day", "period", "zero", "tip"))

p1 <- num(kb_value("Part 1 prediction model", "RMSE ([0-9.]+), MAE ([0-9.]+)"))
yj <- num(kb_value("YJ prediction model", "RMSE ([0-9.]+), MAE ([0-9.]+)"))
yj_coef <- kb_value("YJ prediction model", "predicted tip = (-?)\\$([0-9.]+) \\+ ([0-9.]+) x pre-tip fare")
yj_coef <- c(intercept = num(yj_coef[2]) * if (yj_coef[1] == "-") -1 else 1, slope = num(yj_coef[3]))
yj_max_fare <- 20   # the YJ model's scope, stated in the knowledge base
predict_tip <- function(fare) yj_coef[["intercept"]] + yj_coef[["slope"]] * fare
# Bronson's zero-tip model: optional (only when its insight file is present)
has_bronson <- "## Bronson zero-tip model" %in% kb
if (has_bronson) br <- num(kb_value("Bronson zero-tip model",
  "ROC AUC ([0-9.]+), PR AUC ([0-9.]+) \\(([0-9.]+) times"))

# ---- Chart style (YJ's palette) ---------------------------------------------------------------
chart_blue <- "#175CD3"; chart_light <- "#A9C5EB"; chart_gold <- "#D9A420"
plot_theme <- theme_minimal(base_size = 12) + theme(
  panel.grid.minor = element_blank(), panel.grid.major.x = element_blank(),
  axis.ticks = element_blank(), legend.position = "bottom", legend.title = element_blank(),
  strip.text = element_text(face = "bold", hjust = 0))

# Mean tip ($) and mean tip rate (%) side by side, one bar per group, in file order
tip_and_rate_plot <- function(d, xlab, dodge = 1) {   # dodge = 2 staggers long x labels
  long <- rbind(data.frame(group = d$group, metric = "Mean tip ($)", value = num(d$tip)),
                data.frame(group = d$group, metric = "Mean tip rate (%)", value = num(d$rate)))
  long$group <- factor(long$group, levels = unique(d$group))
  long$label <- ifelse(long$metric == "Mean tip ($)", sprintf("$%.2f", long$value), sprintf("%.1f%%", long$value))
  ggplot(long, aes(group, value)) + geom_col(fill = chart_blue, width = 0.6) +
    geom_text(aes(label = label), vjust = -0.4, size = 3.3) +
    facet_wrap(~metric, scales = "free_y") +
    scale_x_discrete(guide = guide_axis(n.dodge = dodge)) +
    scale_y_continuous(expand = expansion(mult = c(0, 0.15))) +
    labs(x = xlab, y = NULL) + plot_theme
}

card_plot <- function(title, id, note)
  card(card_header(title), plotOutput(id, height = "260px"), card_footer(note))

# ---- Pages ------------------------------------------------------------------------------------
insights_page <- chat_nav_panel("Insights", icon = icon("chart-column"), content_width = "min(1200px, 100%)",
  layout_column_wrap(width = 1/4,
    value_box("Non-airport mean tip", paste0("$", airport$tip[airport$group == "Non-airport"]),
              paste0(airport$rate[airport$group == "Non-airport"], "% of fare")),
    value_box("Airport mean tip", paste0("$", airport$tip[airport$group == "Airport"]),
              paste0(airport$rate[airport$group == "Airport"], "% of fare")),
    value_box("Part 1 test RMSE", sprintf("$%.2f", p1[1]), "Non-airport trips, target <= $2"),
    value_box("YJ validation RMSE", sprintf("$%.2f", yj[1]), "Fares up to $20, target <= $2")),
  layout_column_wrap(width = 1/2,
    card_plot("Airport vs non-airport", "airport_chart",
              "JFK and LaGuardia trips tip more dollars but a smaller share of the fare."),
    card_plot("Trip distance (miles)", "distance_chart",
              "Longer trips: bigger tips in dollars, lower tip rate."),
    card_plot("Pre-tip fare (YJ, weighted)", "fare_chart",
              "Higher fares: bigger dollar tips, generally lower tip rate."),
    card_plot("Zero card tips by time of day (YJ, weighted)", "time_chart",
              "A recorded zero does not rule out a cash tip.")),
  p(class = "text-muted small", "Descriptive associations from 2024 credit-card trips, not causal effects."))

estimator_page <- chat_nav_panel("Tip estimator", icon = icon("calculator"), content_width = "min(1200px, 100%)",
  layout_columns(col_widths = c(4, 8),
    card(card_header("YJ model: estimate a recorded tip"),
      numericInput("fare", "Pre-tip fare (USD)", 15, min = 0.01, max = yj_max_fare, step = 0.01, width = "100%"),
      p(class = "text-muted small", "Total charges before the tip: fare, taxes, surcharges and tolls."),
      uiOutput("prediction")),
    card(card_header("Prediction line"), plotOutput("predict_chart", height = "300px"),
      card_footer(sprintf("Predicted tip = $%.2f + %s x pre-tip fare, for fares up to $%d. Point estimate only; the YJ model has no independent holdout yet.",
                          yj_coef[["intercept"]], format(yj_coef[["slope"]]), yj_max_fare)))))

models_page <- chat_nav_panel("Models", icon = icon("scale-balanced"), content_width = "min(1200px, 100%)",
  layout_column_wrap(width = 1/2,
    card(card_header("Part 1: non-airport trips"),
         layout_column_wrap(width = 1/2,
           value_box("Test RMSE", sprintf("$%.3f", p1[1]), "Target <= $2.00"),
           value_box("Test MAE", sprintf("$%.3f", p1[2]), "Target <= $1.50")),
         markdown(kb_section("Part 1 prediction model"))),
    card(card_header("YJ: fares up to $20"),
         layout_column_wrap(width = 1/2,
           value_box("Validation RMSE", sprintf("$%.3f", yj[1]), "Target <= $2.00"),
           value_box("Validation MAE", sprintf("$%.3f", yj[2]), "Target <= $1.50")),
         markdown(kb_section("YJ prediction model")))),
  if (has_bronson)
    card(card_header("Bronson: will the tip be $0?"),
         layout_column_wrap(width = 1/2,
           value_box("Test ROC AUC", sprintf("%.3f", br[1]), "0.5 = coin flip"),
           value_box("Test PR AUC", sprintf("%.3f", br[2]), sprintf("%.1f times the $0-tip share", br[3]))),
         markdown(kb_section("Bronson zero-tip model"))),
  card(class = "border-warning", card_body(markdown(kb_section("Comparing the models")))))

# RAG evaluation: results written by eval_rag.r (optional; the page says how to make them)
eval_path <- rag_eval_file(store_path)
eval_res <- if (file.exists(eval_path)) read.csv(eval_path, stringsAsFactors = FALSE) else NULL
eval_page <- chat_nav_panel("Evaluation", icon = icon("clipboard-check"), content_width = "min(1200px, 100%)",
  if (is.null(eval_res)) card(card_body(markdown(c(
    "**No evaluation results yet.** From the repository root, run:", "",
    "    Rscript eval_rag.r", "",
    "It asks the chat a fixed set of test questions, scores retrieval and answers, and writes",
    paste0("`", eval_path, "`. Restart the app to see the results here."))))) else tagList(
    if (!identical(eval_res$store_stamp[1], store_stamp))
      div(class = "alert alert-warning",
          "These results were measured on an older store. Re-run eval_rag.r after build_store.r."),
    do.call(layout_column_wrap, c(list(width = 1/3), with(rag_eval_summary(eval_res),
      Map(function(m, v) value_box(m, v), metric, value, USE.NAMES = FALSE)))),
    card(card_header("How each metric is measured"), tableOutput("eval_metrics")),
    card(card_header(sprintf("Per question (run %s, %d questions)", eval_res$run_at[1], nrow(eval_res))),
         div(class = "table-responsive", tableOutput("eval_questions")))))

sources_page <- chat_nav_panel("Sources", icon = icon("book"),
  p("Everything in this app comes from these insight files (one per analysis), written by the last pipeline run."),
  downloadButton("download_kb", "Download knowledge base (.md)"),
  hr(), markdown(kb))

# ---- Chat ------------------------------------------------------------------------------------
# The system prompt and retrieval settings live in rag_config.r, shared with eval_rag.r.

greeting <- chat_greeting(
  "## 2024 NYC Yellow Taxi tipping Q&A
Ask about airport vs non-airport tipping, trip distance, fare level, time of day, or the three
prediction models (Dave's, Yongjoon's and Bronson's zero-tip model). Charts, a tip estimator
and model results are on the other pages in the menu.

* How do airport trips compare with other trips, in dollars and as a tip rate?
* Do longer trips tip a higher or lower percentage?
* How accurate is the Part 1 model, and what does it cover?
* Can I compare the Part 1 and YJ models' RMSE?",
  persistent = TRUE)

ui <- page_chat(
  title = "NYC Yellow Taxi tipping, 2024",
  id = "chat",
  pages_navbar = list(insights_page, estimator_page, models_page, eval_page, sources_page),
  theme = bs_theme(version = 5, preset = "shiny"))

server <- function(input, output, session) {
  chat_server(id = "chat", client = rag_chat(store), greeting = greeting)

  # Insights charts
  output$airport_chart  <- renderPlot(tip_and_rate_plot(airport, NULL), res = 100)
  output$distance_chart <- renderPlot(tip_and_rate_plot(distance, "Miles"), res = 100)
  output$fare_chart     <- renderPlot(tip_and_rate_plot(fare, "Pre-tip fare", dodge = 2), res = 100)
  output$time_chart <- renderPlot({
    d <- transform(timing, zero = num(zero), period = factor(period, levels = unique(period)))
    ggplot(d, aes(period, zero, fill = day)) + geom_col(position = position_dodge(0.7), width = 0.65) +
      geom_text(aes(label = sprintf("%.1f%%", zero)), position = position_dodge(0.7), vjust = -0.4, size = 3) +
      scale_fill_manual(values = c(Weekday = chart_blue, Weekend = chart_light)) +
      scale_y_continuous(expand = expansion(mult = c(0, 0.15))) +
      labs(x = NULL, y = "Zero-tip share (%)") + plot_theme
  }, res = 100)

  # Tip estimator (YJ model)
  fare_in <- reactive({
    validate(need(isTRUE(input$fare > 0 && input$fare <= yj_max_fare),
                  sprintf("Enter a positive fare no greater than $%d.", yj_max_fare)))
    input$fare
  })
  output$prediction <- renderUI({
    x <- fare_in(); y <- predict_tip(x)
    tagList(h2(class = "text-primary", sprintf("$%.2f", y)),
            p(sprintf("Estimated tip rate: %.1f%%", 100 * y / x)),
            p(sprintf("Estimated total: $%.2f", x + y)))
  })
  output$predict_chart <- renderPlot({
    x <- fare_in()
    line <- data.frame(fare = seq(0.01, yj_max_fare, length.out = 200))
    line$tip <- predict_tip(line$fare)
    ggplot(line, aes(fare, tip)) + geom_area(fill = "#EAF2FD") +
      geom_line(colour = chart_blue, linewidth = 1.2) +
      annotate("segment", x = x, xend = x, y = 0, yend = predict_tip(x), colour = "#A4B4CA", linetype = "dashed") +
      annotate("point", x = x, y = predict_tip(x), shape = 21, fill = chart_gold, colour = "white", size = 5) +
      scale_x_continuous(labels = function(v) paste0("$", v), expand = expansion(mult = c(0, 0.03))) +
      scale_y_continuous(labels = function(v) paste0("$", v), expand = expansion(mult = c(0, 0.05))) +
      labs(x = "Pre-tip fare", y = "Predicted tip") + plot_theme
  }, res = 100)

  # RAG evaluation tables
  if (!is.null(eval_res)) {
    output$eval_metrics <- renderTable(setNames(rag_eval_summary(eval_res)[, c("metric", "meaning")],
                                                c("Metric", "How it is measured")))
    output$eval_questions <- renderTable({
      yn <- function(x) ifelse(is.na(x), "", ifelse(x, "Yes", "No"))
      short <- function(x) ifelse(nchar(x) > 220, paste0(substr(x, 1, 220), "..."), x)
      data.frame(Question = eval_res$question, Type = eval_res$type,
                 Expected = ifelse(is.na(eval_res$expected), "(should decline)", eval_res$expected),
                 Retrieved = yn(eval_res$hit_at_k), `Vector rank` = ifelse(is.na(eval_res$vss_rank), "", eval_res$vss_rank),
                 Correct = yn(eval_res$correct), Grounded = yn(eval_res$grounded),
                 `Unsupported numbers` = ifelse(is.na(eval_res$unsupported_numbers), "", eval_res$unsupported_numbers),
                 Seconds = eval_res$seconds, Answer = short(eval_res$answer), check.names = FALSE)
    }, striped = TRUE, spacing = "s")
  }

  output$download_kb <- downloadHandler(filename = "taxi_insights_all.md",
                                        content = function(file) writeLines(kb, file))
}

shinyApp(ui, server)
