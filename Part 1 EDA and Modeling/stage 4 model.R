# DS 6306 - Random Forest (safer / memory-conscious version)

library(dplyr)
library(arrow)
library(ranger)

# ---- Stage 1: Load ----
cat("=== Stage 1: Load sample ===\n")
data_dir <- "taxi_data"
parquet_path <- file.path(data_dir, "sample_2024_credit.parquet")
rds_path     <- file.path(data_dir, "sample_2024_credit.rds")

sample_taxi <- if (file.exists(parquet_path)) {
  read_parquet(parquet_path)
} else if (file.exists(rds_path)) {
  readRDS(rds_path)
} else {
  stop("Sample file not found.")
}
cat("Rows loaded:", nrow(sample_taxi), "\n")

# ---- Stage 2: Features + clean ----
cat("=== Stage 2: Features + clean ===\n")
if (!"dow" %in% names(sample_taxi)) {
  stop("Column 'dow' is missing from sample_taxi.")
}

sample_taxi <- sample_taxi %>%
  mutate(
    is_airport = factor(PULocationID %in% c(132, 138), levels = c(FALSE, TRUE)),
    log_distance = log(pmax(trip_distance, 0.1)),
    hour_f = factor(hour),
    dow_f = factor(dow),
    PUBorough = factor(if_else(is.na(PUBorough) | PUBorough == "", "Unknown", as.character(PUBorough)))
  ) %>%
  select(
    tip_amount, log_distance, is_airport, hour, passenger_count,
    duration_min, hour_f, dow_f, PUBorough, fare_amount
  ) %>%
  na.omit()

cat("Rows after na.omit:", nrow(sample_taxi), "\n")

# ---- Stage 3: Split & align factor levels ----
set.seed(42)
train_idx <- sample(seq_len(nrow(sample_taxi)), size = floor(0.8 * nrow(sample_taxi)))
train <- sample_taxi[train_idx, , drop = FALSE]
test  <- sample_taxi[-train_idx, , drop = FALSE]

factor_cols <- names(Filter(is.factor, train))
for (col in factor_cols) {
  lvls <- levels(train[[col]])
  test[[col]] <- factor(as.character(test[[col]]), levels = lvls)
}
test <- na.omit(test)

cat("Train:", nrow(train), "  Test:", nrow(test), "\n")

eval_metrics <- function(actual, pred) {
  valid <- !is.na(actual) & !is.na(pred)
  diff <- actual[valid] - pred[valid]
  c(
    rmse = sqrt(mean(diff^2)),
    mae  = mean(abs(diff))
  )
}

# ---- Stage 4: Linear model (full train) ----
cat("\n=== Stage 4: Linear model ===\n")
lm_cols <- c("tip_amount", "log_distance", "is_airport", "hour", "passenger_count", "duration_min")
lm_model <- lm(
  tip_amount ~ log_distance + is_airport + hour + passenger_count + I(duration_min / 10),
  data = train[, lm_cols, drop = FALSE]
)
lm_preds <- predict(lm_model, newdata = test[, lm_cols, drop = FALSE])
lm_m <- eval_metrics(test$tip_amount, lm_preds)
cat("LM  RMSE:", round(lm_m["rmse"], 3), "  MAE:", round(lm_m["mae"], 3), "\n")

# ---- Stage 5: Random Forest on a smaller sample ----
cat("\n=== Stage 5: Random Forest (smaller sample) ===\n")
set.seed(42)
rf_n <- min(50000L, nrow(train))
rf_train <- dplyr::slice_sample(train, n = rf_n)
cat("RF training rows:", nrow(rf_train), "\n")

rf1_cols <- c("tip_amount", "log_distance", "is_airport", "hour", "passenger_count", "duration_min")
cat("Fitting RF1 (core features)...\n")
t0 <- Sys.time()
rf1 <- ranger(
  formula = tip_amount ~ log_distance + is_airport + hour + passenger_count + duration_min,
  data = rf_train[, rf1_cols, drop = FALSE],
  num.trees = 100,
  mtry = 3,
  min.node.size = 25,
  max.depth = 15,
  importance = "impurity",
  seed = 42,
  num.threads = 2
)
cat("RF1 finished in", round(as.numeric(difftime(Sys.time(), t0, units = "secs")), 1), "sec\n")

rf1_preds <- predict(rf1, data = test[, rf1_cols, drop = FALSE])$predictions
rf1_m <- eval_metrics(test$tip_amount, rf1_preds)
cat("RF1 RMSE:", round(rf1_m["rmse"], 3), "  MAE:", round(rf1_m["mae"], 3), "\n")

rf2_cols <- c("tip_amount", "log_distance", "is_airport", "hour_f", "dow_f",
              "passenger_count", "duration_min", "PUBorough")
cat("\nFitting RF2 (richer features)...\n")
t0 <- Sys.time()
rf2 <- ranger(
  formula = tip_amount ~ log_distance + is_airport + hour_f + dow_f +
    passenger_count + duration_min + PUBorough,
  data = rf_train[, rf2_cols, drop = FALSE],
  num.trees = 100,
  mtry = 4,
  min.node.size = 25,
  max.depth = 15,
  importance = "impurity",
  seed = 42,
  num.threads = 2
)
cat("RF2 finished in", round(as.numeric(difftime(Sys.time(), t0, units = "secs")), 1), "sec\n")

rf2_preds <- predict(rf2, data = test[, rf2_cols, drop = FALSE])$predictions
rf2_m <- eval_metrics(test$tip_amount, rf2_preds)
cat("RF2 RMSE:", round(rf2_m["rmse"], 3), "  MAE:", round(rf2_m["mae"], 3), "\n")

# ---- Stage 6: Importance ----
cat("\n=== Stage 6: Variable importance (RF2) ===\n")
print(sort(rf2$variable.importance, decreasing = TRUE))

# ---- Stage 7: Summary ----
cat("\n=== Stage 7: Summary ===\n")
cat("Linear model  RMSE:", round(lm_m["rmse"], 3), "  MAE:", round(lm_m["mae"], 3), "\n")
cat("RF core       RMSE:", round(rf1_m["rmse"], 3), "  MAE:", round(rf1_m["mae"], 3), "\n")
cat("RF richer     RMSE:", round(rf2_m["rmse"], 3), "  MAE:", round(rf2_m["mae"], 3), "\n")
cat("Target        RMSE <= 2    MAE <= 1.5\n")
cat("\nDone.\n")