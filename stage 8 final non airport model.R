# DS 6306 - Diagnostics for final non-airport model

library(dplyr)
library(arrow)
library(car)       # for VIF
library(ggplot2)

# ---- Load & prepare (same filters as final model) ----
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
  filter(!is_airport) %>%
  select(tip_amount, log_distance, hour_f,
         passenger_count, duration_min, PUBorough) %>%
  na.omit() %>%
  mutate(tip_amount = pmin(tip_amount, 25))   # $25 cap

set.seed(42)
train_idx <- sample(nrow(sample_taxi), 0.8 * nrow(sample_taxi))
train <- sample_taxi[train_idx, ]
test  <- sample_taxi[-train_idx, ]

# ---- Fit final model ----
m <- lm(tip_amount ~ poly(log_distance, 2) + duration_min +
          hour_f + PUBorough + passenger_count,
        data = train)

preds <- predict(m, test)
rmse <- sqrt(mean((test$tip_amount - preds)^2))
mae  <- mean(abs(test$tip_amount - preds))
cat(sprintf("Final model  RMSE: %.3f   MAE: %.3f\n\n", rmse, mae))

# ---- Residual diagnostics ----
cat("=== Residual summary ===\n")
print(summary(residuals(m)))

# Residual vs fitted
p_resid <- ggplot(data.frame(fitted = fitted(m), resid = residuals(m)),
                  aes(fitted, resid)) +
  geom_point(alpha = 0.15, size = 0.6) +
  geom_hline(yintercept = 0, color = "red") +
  labs(title = "Residuals vs Fitted", x = "Fitted", y = "Residuals") +
  theme_minimal()
print(p_resid)

# Q-Q plot
qqnorm(residuals(m), main = "Normal Q-Q")
qqline(residuals(m), col = "red")

# ---- Multicollinearity ----
cat("\n=== VIF ===\n")
print(vif(m))

# ---- Model summary (for write-up) ----
cat("\n=== Model summary ===\n")
print(summary(m))