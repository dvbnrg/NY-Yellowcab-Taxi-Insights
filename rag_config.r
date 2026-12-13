# rag_config.r: the chat's RAG setup, shared by chat_app.r and eval_rag.r
#
# One place for the system prompt, the retrieval settings and the chat client, so the
# evaluation (eval_rag.r) scores exactly what the app serves. Sourced, not run on its own.
# Needs ellmer and ragnar loaded, and GEMINI_API_KEY set.

rag_top_k <- 4   # chunks the retrieval tool returns per search

# No numbers are written here: every figure must come from the retrieved text, so the app
# always matches the latest pipeline run.
rag_system_prompt <- "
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
   Bronson's model predicts whether a tip is $0 (a classifier scored by ROC AUC, precision
   and recall), so it has no RMSE either. Each retrieved chunk names its analysis; say whose
   finding you are quoting.
6. Airport and distance questions: report both the dollar tip and the tip rate (tip / fare).
7. If a search returns nothing new, use what was retrieved earlier in this conversation.
8. For a tip estimate on a specific fare, point the user to the Tip estimator page.
"

# A fresh Gemini chat with the store's retrieval tool registered
rag_chat <- function(store) {
  client <- ellmer::chat_google_gemini(system_prompt = rag_system_prompt)
  ragnar::ragnar_register_tool_retrieve(
    chat = client, store = store, top_k = rag_top_k,
    store_description = paste(
      "Findings from the 2024 NYC Yellow Taxi tipping pipeline: airport, distance, fare and",
      "time-of-day tipping; Part 1, YJ and Bronson prediction models, accuracy and diagnostics."))
  client
}

# ---- Evaluation summary (eval_rag.r writes the per-question file; the app shows it) ----------
rag_eval_file <- function(store_path) file.path(dirname(store_path), "rag_eval.csv")

# One row per metric from eval_rag.r's per-question results
rag_eval_summary <- function(d) {
  in_kb <- d$type != "out_of_scope"
  pct <- function(x) sprintf("%.0f%% (%d of %d)", 100 * mean(x), sum(x), length(x))
  data.frame(
    metric = c(sprintf("Retrieval hit rate @%d", rag_top_k), sprintf("MRR @%d", rag_top_k),
               "Answer accuracy", "Groundedness", "Out-of-scope refusals", "Median latency"),
    value = c(pct(d$hit_at_k[in_kb]), sprintf("%.2f", mean(d$reciprocal_rank[in_kb])),
              pct(d$correct[in_kb]), pct(d$grounded), pct(d$refused[!in_kb]),
              sprintf("%.1f s", stats::median(d$seconds))),
    meaning = c(
      "Share of in-scope questions where a chunk holding the expected fact is among the chunks the chat's retrieval returns (hybrid: vector + BM25).",
      "Mean of 1 / rank of the first chunk holding the expected fact, in vector-similarity order (0 if not in the top k). 1 = always ranked first.",
      "Share of in-scope questions whose answer states the expected figure (or, for the model-comparison question, declines to compare).",
      "Share of answers where every number quoted also appears in the insight files or the question. Catches invented or computed figures.",
      "Share of questions the insight files cannot answer where the chat says so instead of guessing.",
      "Middle time from question to full answer, including retrieval."))
}
