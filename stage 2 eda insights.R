# DS 6306 - Insights EDA (2024 credit-card sample)
# Assumes sample was saved as sample_2024_credit.parquet or .rds

library(dplyr)
library(ggplot2)
library(lubridate)
library(arrow)
library(readr)

# ---- Stage 1: Load sample ----
cat("=== Stage 1: Load sample ===\n")
data_dir <- "taxi_data"

# Prefer parquet; fall back to RDS
parquet_path <- file.path(data_dir, "sample_2024_credit.parquet")
rds_path     <- file.path(data_dir, "sample_2024_credit.rds")

if (file.exists(parquet_path)) {
  cat("Loading from parquet...\n")
  sample_taxi <- read_parquet(parquet_path)
} else if (file.exists(rds_path)) {
  cat("Loading from RDS...\n")
  sample_taxi <- readRDS(rds_path)
} else {
  stop("No sample file found. Run the data prep script first.")
}

cat("Rows loaded:", nrow(sample_taxi), "\n")
cat("Columns:", paste(names(sample_taxi), collapse = ", "), "\n\n")

# ---- Stage 2: Basic tip overview ----
cat("=== Stage 2: Basic tip overview ===\n")
cat("Tip amount summary:\n")
print(summary(sample_taxi$tip_amount))
cat("\nTip rate summary:\n")
print(summary(sample_taxi$tip_rate))
cat("\nZero-tip share:", mean(sample_taxi$tip_amount == 0), "\n\n")

# ---- Stage 3: Time of day ----
cat("=== Stage 3: Time of day ===\n")
hour_summary <- sample_taxi %>%
  group_by(hour) %>%
  summarise(
    n = n(),
    mean_tip = mean(tip_amount),
    median_tip = median(tip_amount),
    mean_rate = mean(tip_rate),
    .groups = "drop"
  )

print(hour_summary, n = 24)

# Optional plot
# ggplot(hour_summary, aes(hour, mean_tip)) +
#   geom_line() + geom_point() +
#   labs(title = "Mean tip by hour", y = "Mean tip ($)")

# ---- Stage 4: Borough / zone ----
cat("\n=== Stage 4: Borough / zone ===\n")
borough_summary <- sample_taxi %>%
  group_by(PUBorough) %>%
  summarise(
    n = n(),
    mean_tip = mean(tip_amount),
    mean_rate = mean(tip_rate),
    .groups = "drop"
  ) %>%
  arrange(desc(n))

print(borough_summary)

# Airport check (common IDs)
airport_summary <- sample_taxi %>%
  mutate(is_airport = PULocationID %in% c(132, 138)) %>%  # JFK, LGA
  group_by(is_airport) %>%
  summarise(
    n = n(),
    mean_tip = mean(tip_amount),
    mean_rate = mean(tip_rate),
    .groups = "drop"
  )

cat("\nAirport vs non-airport:\n")
print(airport_summary)

# ---- Stage 5: Distance and duration ----
cat("\n=== Stage 5: Distance and duration ===\n")
sample_taxi <- sample_taxi %>%
  mutate(
    dist_bin = cut(trip_distance,
                   breaks = c(0, 1, 2, 5, 10, 20, Inf),
                   labels = c("0-1", "1-2", "2-5", "5-10", "10-20", "20+")),
    dur_bin = cut(duration_min,
                  breaks = c(0, 5, 10, 15, 30, 60, Inf),
                  labels = c("0-5", "5-10", "10-15", "15-30", "30-60", "60+"))
  )

dist_summary <- sample_taxi %>%
  group_by(dist_bin) %>%
  summarise(
    n = n(),
    mean_tip = mean(tip_amount),
    mean_rate = mean(tip_rate),
    .groups = "drop"
  )

cat("By distance bin:\n")
print(dist_summary)

dur_summary <- sample_taxi %>%
  group_by(dur_bin) %>%
  summarise(
    n = n(),
    mean_tip = mean(tip_amount),
    mean_rate = mean(tip_rate),
    .groups = "drop"
  )

cat("\nBy duration bin:\n")
print(dur_summary)

# ---- Stage 6: Interaction candidates ----
cat("\n=== Stage 6: Interaction candidates ===\n")
hour_borough <- sample_taxi %>%
  filter(PUBorough %in% c("Manhattan", "Queens", "Brooklyn")) %>%
  group_by(PUBorough, hour) %>%
  summarise(mean_tip = mean(tip_amount), n = n(), .groups = "drop") %>%
  filter(n >= 100)

cat("Mean tip by hour x borough (top boroughs):\n")
print(hour_borough, n = 30)

# ---- Stage 7: Done ----
cat("\n=== Stage 7: Done ===\n")
cat("Review the summaries above to pick your two insights.\n")
cat("Strong candidates usually include time-of-day and airport/zone effects.\n")