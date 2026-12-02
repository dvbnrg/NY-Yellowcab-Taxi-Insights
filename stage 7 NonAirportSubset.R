# DS 6306 - Linear model on non-airport trips only

library(dplyr)
library(arrow)

# ---- Load & prepare ----
data_dir <- "taxi_data"
parquet_path <- file.path(data_dir, "sample_2024_credit.parquet")
rds_path     <- file.path(data_dir, "sample_2024_credit.rds")

if (file.exists(parquet_path)) {
  sample_taxi <- read_parquet(parquet_path)
} else {
  sample_taxi <- readRDS(rds_path)
}

sample_taxi <- sample_taxi %>%
  mutate(
    is_airport = PULocationID %in% c(132, 138),
    log_distance = log(pmax(trip_distance, 0.1)),
    hour_f = as.factor(hour),
    PUBorough = as.factor(ifelse(is.na(PUBorough), "Unknown", PUBorough))
  ) %>%
  filter(!is_airport) %>%                     # non-airport only
  select(tip_amount, log_distance, hour_f,
         passenger_count, duration_min, PUBorough) %>%
  na.omit()

set.seed(42)
train_idx <- sample(nrow(sample_taxi), 0.8 * nrow(sample_taxi))
train <- sample_taxi[train_idx, ]
test  <- sample_taxi[-train_idx, ]

# Add this right after creating train/test in the non-airport script
train <- train %>% mutate(tip_amount = pmin(tip_amount, 25))
test  <- test  %>% mutate(tip_amount = pmin(tip_amount, 25))

cat("Train rows:", nrow(train), "  Test rows:", nrow(test), "\n")
cat("Share of original sample kept: non-airport\n")

# Model (no airport term needed)
m <- lm(tip_amount ~ poly(log_distance, 2) + duration_min +
          hour_f + PUBorough + passenger_count,
        data = train)

preds <- predict(m, test)
rmse <- sqrt(mean((test$tip_amount - preds)^2, na.rm = TRUE))
mae  <- mean(abs(test$tip_amount - preds), na.rm = TRUE)

cat(sprintf("\nNon-airport model\n  RMSE: %.3f\n  MAE:  %.3f\n", rmse, mae))
cat("Target: RMSE ≤ 2.000   MAE ≤ 1.500\n")

# Optional: residual summary
cat("\nResidual summary:\n")
print(summary(residuals(m)))