# DS 6306 - Insights + First Linear Model (Refined)
# Loads credit-card sample, builds clean insight plots (with bar + line overlay), fits baseline lm

library(dplyr)
library(ggplot2)
library(arrow)
library(broom)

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
cat("Rows:", nrow(sample_taxi), "\n\n")

# ---- Stage 2: Insight features ----
cat("=== Stage 2: Create insight features ===\n")
sample_taxi <- sample_taxi %>%
  mutate(
    is_airport = PULocationID %in% c(1, 132, 138), # EWR, JFK, LGA
    dist_bin = cut(
      trip_distance,
      breaks = c(-Inf, 0, 1, 2, 5, 10, 20, Inf),
      labels = c("0", "0-1", "1-2", "2-5", "5-10", "10-20", "20+")
    ),
    log_dist_pos = if_else(trip_distance > 0, log(trip_distance), NA_real_),
    dur_10m = duration_min / 10,
    hour_f = factor(hour)
  )

# ---- Stage 3: Insight 1 - Airport ----
cat("=== Stage 3: Insight 1 - Airport effect ===\n")
airport_summary <- sample_taxi %>%
  group_by(is_airport) %>%
  summarise(
    n = n(),
    mean_tip = mean(tip_amount, na.rm = TRUE),
    median_tip = median(tip_amount, na.rm = TRUE),
    mean_rate = mean(tip_rate, na.rm = TRUE),
    .groups = "drop"
  )
print(airport_summary)

p1 <- ggplot(sample_taxi, aes(x = is_airport, y = tip_amount, fill = is_airport)) +
  geom_boxplot(outlier.alpha = 0.08) +
  coord_cartesian(ylim = c(0, 25)) +
  scale_x_discrete(labels = c("FALSE" = "Non-airport", "TRUE" = "Airport")) +
  labs(
    title = "Tip Amount: Airport vs Non-Airport Pickups (Zoomed 0-$25)",
    x = NULL,
    y = "Tip Amount ($)"
  ) +
  theme_minimal() +
  theme(legend.position = "none")
print(p1)

# ---- Stage 4: Insight 2 - Distance (Bar + Line Overlay) ----
cat("\n=== Stage 4: Insight 2 - Distance effect ===\n")
dist_summary <- sample_taxi %>%
  filter(!is.na(dist_bin)) %>%
  group_by(dist_bin) %>%
  summarise(
    n = n(),
    mean_tip = mean(tip_amount, na.rm = TRUE),
    mean_rate = mean(tip_rate, na.rm = TRUE),
    .groups = "drop"
  )
print(dist_summary)

max_tip  <- max(dist_summary$mean_tip, na.rm = TRUE)
max_rate <- max(dist_summary$mean_rate, na.rm = TRUE)
rate_scale <- if (max_rate > 0) max_tip / max_rate else 1

p2 <- ggplot(dist_summary, aes(x = dist_bin)) +
  geom_col(aes(y = mean_tip), fill = "steelblue", alpha = 0.85) +
  geom_line(
    aes(y = mean_rate * rate_scale, group = 1, color = "Mean Tip Rate"),
    linewidth = 1.1
  ) +
  geom_point(
    aes(y = mean_rate * rate_scale, color = "Mean Tip Rate"),
    size = 2.2
  ) +
  scale_y_continuous(
    name = "Mean Tip Amount ($)",
    sec.axis = sec_axis(~ . / rate_scale, name = "Mean Tip Rate (ratio)")
  ) +
  scale_color_manual(values = c("Mean Tip Rate" = "darkred")) +
  labs(
    title = "Mean Tip Amount and Tip Rate by Distance Bin",
    x = "Trip Distance (miles)",
    color = NULL
  ) +
  theme_minimal() +
  theme(legend.position = "top")
print(p2)

# ---- Stage 5: First linear model ----
cat("\n=== Stage 5: Linear model ===\n")
model_formula <- if ("PUBorough" %in% names(sample_taxi)) {
  tip_amount ~ log_dist_pos + is_airport + hour_f + passenger_count + dur_10m + PUBorough
} else {
  tip_amount ~ log_dist_pos + is_airport + hour_f + passenger_count + dur_10m
}

model <- lm(model_formula, data = sample_taxi, na.action = na.exclude)

cat("Model summary:\n")
print(summary(model))

preds <- predict(model, newdata = sample_taxi)
valid <- !is.na(sample_taxi$tip_amount) & !is.na(preds)
rmse <- sqrt(mean((sample_taxi$tip_amount[valid] - preds[valid])^2))
mae  <- mean(abs(sample_taxi$tip_amount[valid] - preds[valid]))

cat("\nIn-sample performance (n =", sum(valid), "rows):\n")
cat("  RMSE:", round(rmse, 3), "\n")
cat("  MAE: ", round(mae, 3), "\n")
cat("  Target: RMSE <= 2 and MAE <= 1.5\n")

cat("\nResidual summary:\n")
print(summary(residuals(model)))

# ---- Stage 6: Done ----
cat("\n=== Stage 6: Done ===\n")
cat("Check RMSE/MAE against targets and inspect residual spread before adding interactions.\n")