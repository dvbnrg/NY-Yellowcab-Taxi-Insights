# DS 6306 - Improved linear model comparison

library(dplyr)
library(arrow)

# ---- 1. Load & prepare ----
data_dir <- "taxi_data"
parquet_path <- file.path(data_dir, "sample_2024_credit.parquet")
rds_path     <- file.path(data_dir, "sample_2024_credit.rds")

sample_taxi <- if (file.exists(parquet_path)) {
  read_parquet(parquet_path)
} else if (file.exists(rds_path)) {
  readRDS(rds_path)
} else {
  stop("Sample file not found in ", data_dir)
}

sample_taxi <- sample_taxi %>%
  mutate(
    is_airport = factor(PULocationID %in% c(132, 138), levels = c(FALSE, TRUE)),
    log_distance = log(pmax(trip_distance, 0.1)),
    hour_f = factor(hour),
    PUBorough = factor(if_else(is.na(PUBorough) | PUBorough == "", "Unknown", as.character(PUBorough)))
  ) %>%
  select(
    tip_amount, log_distance, is_airport, hour, hour_f,
    passenger_count, duration_min, PUBorough
  ) %>%
  na.omit()

set.seed(42)
train_idx <- sample(seq_len(nrow(sample_taxi)), size = floor(0.8 * nrow(sample_taxi)))
train <- sample_taxi[train_idx, , drop = FALSE]
test  <- sample_taxi[-train_idx, , drop = FALSE]

# Align factor levels from train to test
factor_cols <- names(Filter(is.factor, train))
for (col in factor_cols) {
  lvls <- levels(train[[col]])
  test[[col]] <- factor(as.character(test[[col]]), levels = lvls)
}
test <- na.omit(test)

# Helper to evaluate a model on a target vector
eval_model <- function(formula, name, train_df = train, test_df = test, actual = test$tip_amount) {
  m <- lm(formula, data = train_df)
  preds <- predict(m, newdata = test_df)
  valid <- !is.na(actual) & !is.na(preds)
  err <- actual[valid] - preds[valid]
  rmse <- sqrt(mean(err^2))
  mae  <- mean(abs(err))
  r2   <- summary(m)$r.squared
  cat(sprintf("%-32s  RMSE: %6.3f   MAE: %6.3f   Train R2: %5.3f\n", name, rmse, mae, r2))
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

# 4. Quadratic distance (raw = TRUE for transparent coefficients)
eval_model(
  tip_amount ~ poly(log_distance, 2, raw = TRUE) + duration_min + is_airport + hour_f + PUBorough + passenger_count,
  "4. Quadratic distance"
)

# 5. Interaction + quadratic
eval_model(
  tip_amount ~ poly(log_distance, 2, raw = TRUE) * is_airport + duration_min + hour_f + PUBorough + passenger_count,
  "5. Quad + airport interaction"
)

# 6. Winsorized target ($30 cap): evaluated on capped target & raw test target
train_w <- train %>% mutate(tip_amount = pmin(tip_amount, 30))
test_w  <- test  %>% mutate(tip_amount = pmin(tip_amount, 30))

eval_model(
  tip_amount ~ poly(log_distance, 2, raw = TRUE) * is_airport + duration_min + hour_f + PUBorough + passenger_count,
  "6a. #5 capped ($30 target)",
  train_df = train_w,
  test_df  = test_w,
  actual   = test_w$tip_amount
)

m6 <- lm(
  tip_amount ~ poly(log_distance, 2, raw = TRUE) * is_airport + duration_min + hour_f + PUBorough + passenger_count,
  data = train_w
)
preds6_raw <- predict(m6, newdata = test)
valid6 <- !is.na(test$tip_amount) & !is.na(preds6_raw)
err6_raw <- test$tip_amount[valid6] - preds6_raw[valid6]
cat(sprintf(
  "%-32s  RMSE: %6.3f   MAE: %6.3f   Train R2: %5.3f\n",
  "6b. #5 capped (raw test y)",
  sqrt(mean(err6_raw^2)),
  mean(abs(err6_raw)),
  summary(m6)$r.squared
))

cat("\nTarget: RMSE <= 2.000   MAE <= 1.500\n")