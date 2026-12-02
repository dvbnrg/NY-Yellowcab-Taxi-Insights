# DS 6306 - Random Forest (safer / memory-conscious version)

library(dplyr)
library(arrow)
library(ranger)

# ---- Stage 1: Load ----
cat("=== Stage 1: Load sample ===\n")
data_dir <- "taxi_data"
parquet_path <- file.path(data_dir, "sample_2024_credit.parquet")
rds_path     <- file.path(data_dir, "sample_2024_credit.rds")

if (file.exists(parquet_path)) {
  sample_taxi <- read_parquet(parquet_path)
} else if (file.exists(rds_path)) {
  sample_taxi <- readRDS(rds_path)
} else {
  stop("Sample file not found.")
}
cat("Rows loaded:", nrow(sample_taxi), "\n")

# ---- Stage 2: Features + clean ----
cat("=== Stage 2: Features + clean ===\n")
sample_taxi <- sample_taxi %>%
  mutate(
    is_airport = as.factor(PULocationID %in% c(132, 138)),
    log_distance = log(pmax(trip_distance, 0.1)),
    hour_f = as.factor(hour),
    dow_f = as.factor(dow),
    PUBorough = as.factor(ifelse(is.na(PUBorough), "Unknown", PUBorough))
  ) %>%
  select(tip_amount, log_distance, is_airport, hour, passenger_count,
         duration_min, hour_f, dow_f, PUBorough, fare_amount) %>%
  na.omit()

cat("Rows after na.omit:", nrow(sample_taxi), "\n")

# ---- Stage 3: Split ----
set.seed(42)
train_idx <- sample(nrow(sample_taxi), 0.8 * nrow(sample_taxi))
train <- sample_taxi[train_idx, ]
test  <- sample_taxi[-train_idx, ]
cat("Train:", nrow(train), "  Test:", nrow(test), "\n")

# ---- Stage 4: Linear model (full train) ----
cat("\n=== Stage 4: Linear model ===\n")
lm_model <- lm(tip_amount ~ log_distance + is_airport + hour + passenger_count +
                 I(duration_min / 10),
               data = train)
lm_preds <- predict(lm_model, test)
lm_rmse <- sqrt(mean((test$tip_amount - lm_preds)^2, na.rm = TRUE))
lm_mae  <- mean(abs(test$tip_amount - lm_preds), na.rm = TRUE)
cat("LM  RMSE:", round(lm_rmse, 3), "  MAE:", round(lm_mae, 3), "\n")

# ---- Stage 5: Random Forest on a smaller sample ----
cat("\n=== Stage 5: Random Forest (smaller sample) ===\n")
set.seed(42)
rf_n <- min(50000, nrow(train))          # start with 50k; raise if it works
rf_train <- train %>% slice_sample(n = rf_n)
cat("RF training rows:", nrow(rf_train), "\n")

cat("Fitting RF1 (core features)...\n")
t0 <- Sys.time()
rf1 <- ranger(
  tip_amount ~ log_distance + is_airport + hour + passenger_count + duration_min,
  data = rf_train,
  num.trees = 100,          # fewer trees to start
  mtry = 3,
  importance = "impurity",
  seed = 42,
  num.threads = 2           # limit threads if memory is tight
)
cat("RF1 finished in", round(as.numeric(difftime(Sys.time(), t0, units = "secs")), 1), "sec\n")

rf1_preds <- predict(rf1, test)$predictions
rf1_rmse <- sqrt(mean((test$tip_amount - rf1_preds)^2, na.rm = TRUE))
rf1_mae  <- mean(abs(test$tip_amount - rf1_preds), na.rm = TRUE)
cat("RF1 RMSE:", round(rf1_rmse, 3), "  MAE:", round(rf1_mae, 3), "\n")

# Optional richer model (only if RF1 succeeded)
cat("\nFitting RF2 (richer features)...\n")
t0 <- Sys.time()
rf2 <- ranger(
  tip_amount ~ log_distance + is_airport + hour_f + dow_f + passenger_count +
    duration_min + PUBorough,
  data = rf_train,
  num.trees = 100,
  mtry = 4,
  importance = "impurity",
  seed = 42,
  num.threads = 2
)
cat("RF2 finished in", round(as.numeric(difftime(Sys.time(), t0, units = "secs")), 1), "sec\n")

rf2_preds <- predict(rf2, test)$predictions
rf2_rmse <- sqrt(mean((test$tip_amount - rf2_preds)^2, na.rm = TRUE))
rf2_mae  <- mean(abs(test$tip_amount - rf2_preds), na.rm = TRUE)
cat("RF2 RMSE:", round(rf2_rmse, 3), "  MAE:", round(rf2_mae, 3), "\n")

# ---- Stage 6: Importance ----
cat("\n=== Stage 6: Variable importance (RF2) ===\n")
print(sort(rf2$variable.importance, decreasing = TRUE))

# ---- Stage 7: Summary ----
cat("\n=== Stage 7: Summary ===\n")
cat("Linear model  RMSE:", round(lm_rmse, 3), "  MAE:", round(lm_mae, 3), "\n")
cat("RF core       RMSE:", round(rf1_rmse, 3), "  MAE:", round(rf1_mae, 3), "\n")
cat("RF richer     RMSE:", round(rf2_rmse, 3), "  MAE:", round(rf2_mae, 3), "\n")
cat("Target        RMSE ≤ 2    MAE ≤ 1.5\n")
cat("\nDone.\n")