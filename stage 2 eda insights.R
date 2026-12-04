library(dplyr)
library(ggplot2)
library(arrow)
library(readr)

# ---- Stage 1: Load & audit ----
data_dir <- "taxi_data"
parquet_path <- file.path(data_dir, "sample_2024_credit.parquet")
rds_path <- file.path(data_dir, "sample_2024_credit.rds")

sample_taxi <- if (file.exists(parquet_path)) {
  read_parquet(parquet_path)
} else if (file.exists(rds_path)) {
  readRDS(rds_path)
} else {
  stop("No sample file found. Run the data prep script first.")
}

cat("Rows:", nrow(sample_taxi), "| NA tip_rate:", sum(is.na(sample_taxi$tip_rate)),
    "| Zero/neg distance:", sum(sample_taxi$trip_distance <= 0, na.rm = TRUE), "\n")

# Helper for consistent grouped tip metrics
summarise_tips <- function(df, ...) {
  total_n <- nrow(df)
  df %>%
    group_by(...) %>%
    summarise(
      n = n(),
      share = n() / total_n,
      mean_tip = mean(tip_amount, na.rm = TRUE),
      median_tip = median(tip_amount, na.rm = TRUE),
      mean_rate = mean(tip_rate, na.rm = TRUE),
      weighted_rate = if ("fare_amount" %in% names(df)) {
        sum(tip_amount, na.rm = TRUE) / sum(fare_amount, na.rm = TRUE)
      } else {
        NA_real_
      },
      .groups = "drop"
    )
}

# ---- Stage 2: Bins & context flags ----
sample_taxi <- sample_taxi %>%
  mutate(
    is_airport = PULocationID %in% c(1, 132, 138), # EWR, JFK, LGA
    dist_bin = cut(trip_distance,
                   breaks = c(-Inf, 0, 1, 2, 5, 10, 20, Inf),
                   labels = c("0", "0-1", "1-2", "2-5", "5-10", "10-20", "20+")),
    dur_bin = cut(duration_min,
                  breaks = c(-Inf, 0, 5, 10, 15, 30, 60, Inf),
                  labels = c("<=0", "0-5", "5-10", "10-15", "15-30", "30-60", "60+"))
  )

print(summarise_tips(sample_taxi, hour), n = 24)
print(summarise_tips(sample_taxi, PUBorough) %>% arrange(desc(n)))
print(summarise_tips(sample_taxi, is_airport))
print(summarise_tips(sample_taxi, dist_bin))
print(summarise_tips(sample_taxi, dur_bin))

# ---- Stage 3: Interaction & plot ----
hour_borough <- sample_taxi %>%
  filter(PUBorough %in% c("Manhattan", "Queens", "Brooklyn")) %>%
  summarise_tips(PUBorough, hour) %>%
  filter(n >= 100)

print(hour_borough, n = 30)

p_hb <- ggplot(hour_borough, aes(x = hour, y = mean_tip, color = PUBorough)) +
  geom_line(linewidth = 0.9) +
  geom_point(size = 1.8) +
  scale_x_continuous(breaks = seq(0, 23, by = 2)) +
  labs(
    title = "Mean Tip by Pickup Hour and Borough (2024 Credit Sample)",
    subtitle = "Filtered to borough-hour cells with n >= 100",
    x = "Pickup Hour",
    y = "Mean Tip ($)",
    color = "Pickup Borough"
  ) +
  theme_minimal()

print(p_hb)