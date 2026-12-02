# DS 6306 - Insights + First Linear Model
# Loads the credit-card sample, creates insight plots, fits baseline lm

library(dplyr)
library(ggplot2)
library(arrow)
library(broom)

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
cat("Rows:", nrow(sample_taxi), "\n\n")

# ---- Stage 2: Insight features ----
cat("=== Stage 2: Create insight features ===\n")
sample_taxi <- sample_taxi %>%
  mutate(
    is_airport = PULocationID %in% c(132, 138),   # JFK, LGA
    dist_bin = cut(trip_distance,
                   breaks = c(0, 1, 2, 5, 10, 20, Inf),
                   labels = c("0-1", "1-2", "2-5", "5-10", "10-20", "20+")),
    log_distance = log(trip_distance)
  )

# ---- Stage 3: Insight 1 - Airport ----
cat("=== Stage 3: Insight 1 - Airport effect ===\n")
airport_summary <- sample_taxi %>%
  group_by(is_airport) %>%
  summarise(
    n = n(),
    mean_tip = mean(tip_amount),
    median_tip = median(tip_amount),
    mean_rate = mean(tip_rate),
    .groups = "drop"
  )
print(airport_summary)

p1 <- ggplot(sample_taxi, aes(x = is_airport, y = tip_amount, fill = is_airport)) +
  geom_boxplot(outlier.alpha = 0.1) +
  scale_x_discrete(labels = c("FALSE" = "Non-airport", "TRUE" = "Airport")) +
  labs(title = "Tip Amount: Airport vs Non-Airport Pickups",
       x = NULL, y = "Tip Amount ($)") +
  theme_minimal() +
  theme(legend.position = "none")
print(p1)
# ggsave(file.path(data_dir, "insight1_airport_tip.png"), p1, width = 6, height = 4)

# ---- Stage 4: Insight 2 - Distance ----
cat("\n=== Stage 4: Insight 2 - Distance effect ===\n")
dist_summary <- sample_taxi %>%
  group_by(dist_bin) %>%
  summarise(
    n = n(),
    mean_tip = mean(tip_amount),
    mean_rate = mean(tip_rate),
    .groups = "drop"
  )
print(dist_summary)

p2 <- dist_summary %>%
  ggplot(aes(x = dist_bin)) +
  geom_col(aes(y = mean_tip), fill = "steelblue", alpha = 0.8) +
  geom_line(aes(y = mean_rate * 20, group = 1), color = "darkred", linewidth = 1) +  # scaled for dual axis feel
  geom_point(aes(y = mean_rate * 20), color = "darkred") +
  labs(title = "Tip Amount and Tip Rate by Distance",
       x = "Trip Distance (miles)",
       y = "Mean Tip Amount ($)") +
  theme_minimal()
print(p2)
# ggsave(file.path(data_dir, "insight2_distance.png"), p2, width = 7, height = 4)

# ---- Stage 5: First linear model ----
cat("\n=== Stage 5: Linear model ===\n")
# Simple, interpretable starting model
model <- lm(tip_amount ~ log_distance + is_airport + hour + passenger_count +
              I(duration_min / 10),
            data = sample_taxi)

cat("Model summary:\n")
print(summary(model))

# Performance on the sample (in-sample for now)
preds <- predict(model, sample_taxi)
rmse <- sqrt(mean((sample_taxi$tip_amount - preds)^2))
mae  <- mean(abs(sample_taxi$tip_amount - preds))

cat("\nIn-sample performance:\n")
cat("  RMSE:", round(rmse, 3), "\n")
cat("  MAE: ", round(mae, 3), "\n")
cat("  Target: RMSE ≤ 2 and MAE ≤ 1.5\n")

# Quick residual check
cat("\nResidual summary:\n")
print(summary(residuals(model)))

# ---- Stage 6: Done ----
cat("\n=== Stage 6: Done ===\n")
cat("Review the two plots and the model output.\n")
cat("Next: improve the model (add borough, better hour treatment, check assumptions) if needed.\n")