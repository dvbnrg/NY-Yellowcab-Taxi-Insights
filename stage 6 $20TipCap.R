# DS 6306 - Linear model with $20 tip cap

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
    is_airport = as.factor(PULocationID %in% c(132, 138)),
    log_distance = log(pmax(trip_distance, 0.1)),
    hour_f = as.factor(hour),
    PUBorough = as.factor(ifelse(is.na(PUBorough), "Unknown", PUBorough))
  ) %>%
  select(tip_amount, log_distance, is_airport, hour_f,
         passenger_count, duration_min, PUBorough) %>%
  na.omit()

set.seed(42)
train_idx <- sample(nrow(sample_taxi), 0.8 * nrow(sample_taxi))
train <- sample_taxi[train_idx, ]
test  <- sample_taxi[-train_idx, ]

# Cap tips at $20
train_w <- train %>% mutate(tip_amount = pmin(tip_amount, 20))
test_w  <- test  %>% mutate(tip_amount = pmin(tip_amount, 20))

cat("Train rows:", nrow(train_w), "  Test rows:", nrow(test_w), "\n")

# Model
m <- lm(tip_amount ~ poly(log_distance, 2) + duration_min + is_airport +
          hour_f + PUBorough + passenger_count,
        data = train_w)

preds <- predict(m, test_w)
rmse <- sqrt(mean((test_w$tip_amount - preds)^2, na.rm = TRUE))
mae  <- mean(abs(test_w$tip_amount - preds), na.rm = TRUE)

cat(sprintf("\n$20 cap model\n  RMSE: %.3f\n  MAE:  %.3f\n", rmse, mae))
cat("Target: RMSE ≤ 2.000   MAE ≤ 1.500\n")

# Optional: residual summary
cat("\nResidual summary:\n")
print(summary(residuals(m)))