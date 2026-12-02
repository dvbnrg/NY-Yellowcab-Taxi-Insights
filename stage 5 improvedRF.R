# DS 6306 - Improved linear model comparison

library(dplyr)
library(arrow)

# ---- Load & prepare (same as before) ----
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
  select(tip_amount, log_distance, is_airport, hour, hour_f,
         passenger_count, duration_min, PUBorough) %>%
  na.omit()

set.seed(42)
train_idx <- sample(nrow(sample_taxi), 0.8 * nrow(sample_taxi))
train <- sample_taxi[train_idx, ]
test  <- sample_taxi[-train_idx, ]

# Helper to evaluate a model
eval_model <- function(formula, name) {
  m <- lm(formula, data = train)
  preds <- predict(m, test)
  rmse <- sqrt(mean((test$tip_amount - preds)^2, na.rm = TRUE))
  mae  <- mean(abs(test$tip_amount - preds), na.rm = TRUE)
  cat(sprintf("%-28s  RMSE: %5.3f   MAE: %5.3f\n", name, rmse, mae))
  invisible(m)
}

cat("=== Linear model comparison (test set) ===\n\n")

# 1. Original baseline
eval_model(
  tip_amount ~ log_distance + is_airport + hour + passenger_count + I(duration_min / 10),
  "1. Baseline"
)

# 2. Add duration + factor hour + borough
eval_model(
  tip_amount ~ log_distance + duration_min + is_airport + hour_f + PUBorough + passenger_count,
  "2. + duration, hour_f, borough"
)

# 3. Add airport interaction
eval_model(
  tip_amount ~ log_distance * is_airport + duration_min + hour_f + PUBorough + passenger_count,
  "3. + airport interaction"
)

# 4. Quadratic distance
eval_model(
  tip_amount ~ poly(log_distance, 2) + duration_min + is_airport + hour_f + PUBorough + passenger_count,
  "4. Quadratic distance"
)

# 5. Interaction + quadratic
eval_model(
  tip_amount ~ poly(log_distance, 2) * is_airport + duration_min + hour_f + PUBorough + passenger_count,
  "5. Quad + airport interaction"
)

# 6. Winsorized version of #5 (cap tips at $30)
train_w <- train %>% mutate(tip_amount = pmin(tip_amount, 30))
test_w  <- test  %>% mutate(tip_amount = pmin(tip_amount, 30))

m6 <- lm(tip_amount ~ poly(log_distance, 2) * is_airport + duration_min + hour_f + PUBorough + passenger_count,
         data = train_w)
preds6 <- predict(m6, test_w)
rmse6 <- sqrt(mean((test_w$tip_amount - preds6)^2, na.rm = TRUE))
mae6  <- mean(abs(test_w$tip_amount - preds6), na.rm = TRUE)
cat(sprintf("%-28s  RMSE: %5.3f   MAE: %5.3f\n", "6. #5 with tip capped at $30", rmse6, mae6))

cat("\nTarget: RMSE ≤ 2.000   MAE ≤ 1.500\n")