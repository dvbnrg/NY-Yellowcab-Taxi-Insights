# DS 6306 - NYC Yellow Taxi Tips (2024 starter)
# Downloads monthly parquet files, filters to credit card, samples early, cleans, joins zones

library(arrow)
library(dplyr)
library(lubridate)
library(readr)

# ---- 1. Config ----
cat("=== Stage 1: Config ===\n")
months <- sprintf("%02d", 1:3)          # Jan–Mar 2024 (change as needed)
sample_n <- 200000                      # final sample size
data_dir <- "taxi_data"
dir.create(data_dir, showWarnings = FALSE)
cat("Months:", paste(months, collapse = ", "), "\n")
cat("Target sample size:", sample_n, "\n")
cat("Data directory:", data_dir, "\n\n")

# ---- 2. Download monthly files ----
cat("=== Stage 2: Download files ===\n")
files <- paste0("yellow_tripdata_2024-", months, ".parquet")
urls <- paste0(
  "https://huggingface.co/datasets/oddzilla/NY-Yellow-Cab-Taxi/resolve/main/",
  files
)
dest_paths <- file.path(data_dir, files)

for (i in seq_along(urls)) {
  u <- urls[i]
  f <- dest_paths[i]
  cat("  Checking", basename(f), "... ")
  if (!file.exists(f)) {
    cat("downloading\n")
    t0 <- Sys.time()
    download.file(u, f, mode = "wb", quiet = TRUE)
    cat("    Done in", round(as.numeric(difftime(Sys.time(), t0, units = "secs")), 1), "sec\n")
  } else {
    cat("already exists\n")
  }
}
cat("Download stage complete.\n\n")

# ---- 3. Open as Arrow dataset and filter ----
cat("=== Stage 3: Open dataset and filter ===\n")
cat("Opening Arrow dataset...\n")
ds <- open_dataset(dest_paths)
cat("Dataset opened. Starting filter + collect...\n")

t0 <- Sys.time()
clean_taxi <- ds %>%
  filter(
    payment_type == 1,                  # credit card only
    trip_distance > 0,
    trip_distance < 50,
    fare_amount > 0,
    tip_amount >= 0,
    tip_amount < 50,
    total_amount > 0,
    !is.na(passenger_count),
    passenger_count > 0,
    passenger_count <= 6
  ) %>%
  collect()
cat("Filter + collect finished in", round(as.numeric(difftime(Sys.time(), t0, units = "secs")), 1), "sec\n")
cat("Rows after filter:", nrow(clean_taxi), "\n")

# ---- 4. Sample early (before heavy feature work) ----
cat("=== Stage 4: Sampling (early) ===\n")
set.seed(42)
t0 <- Sys.time()
sample_taxi <- clean_taxi %>%
  slice_sample(n = min(sample_n, nrow(clean_taxi)))
cat("Sampling finished in", round(as.numeric(difftime(Sys.time(), t0, units = "secs")), 1), "sec\n")
cat("Sample size:", nrow(sample_taxi), "\n")

# Free the big object
rm(clean_taxi)
gc()

# ---- 5. Add features on the sample only ----
cat("=== Stage 5: Adding features ===\n")
t0 <- Sys.time()
sample_taxi <- sample_taxi %>%
  mutate(
    pickup = ymd_hms(tpep_pickup_datetime),
    dropoff = ymd_hms(tpep_dropoff_datetime),
    duration_min = as.numeric(difftime(dropoff, pickup, units = "mins")),
    hour = hour(pickup),
    dow = wday(pickup, label = TRUE, abbr = TRUE),
    tip_rate = ifelse(fare_amount > 0, tip_amount / fare_amount, NA_real_)
  ) %>%
  filter(
    duration_min > 1,
    duration_min < 120,
    !is.na(tip_rate)
  )
cat("Feature creation finished in", round(as.numeric(difftime(Sys.time(), t0, units = "secs")), 1), "sec\n")
cat("Final rows after feature filter:", nrow(sample_taxi), "\n\n")

# ---- 6. Zone lookup and joins ----
cat("=== Stage 6: Zone lookup and joins ===\n")
cat("Downloading zone lookup...\n")
t0 <- Sys.time()
zones <- read_csv(
  "https://d37ci6vzurychx.cloudfront.net/misc/taxi_zone_lookup.csv",
  show_col_types = FALSE
)
cat("Zone lookup loaded in", round(as.numeric(difftime(Sys.time(), t0, units = "secs")), 1), "sec\n")
cat("Zones rows:", nrow(zones), "\n")

cat("Joining zones...\n")
t0 <- Sys.time()
sample_taxi <- sample_taxi %>%
  left_join(zones %>% rename(PULocationID = LocationID,
                             PUZone = Zone,
                             PUBorough = Borough),
            by = "PULocationID") %>%
  left_join(zones %>% rename(DOLocationID = LocationID,
                             DOZone = Zone,
                             DOBorough = Borough),
            by = "DOLocationID")
cat("Joins finished in", round(as.numeric(difftime(Sys.time(), t0, units = "secs")), 1), "sec\n\n")

# ---- 7. Quick checks ----
cat("=== Stage 7: Summary ===\n")
glimpse(sample_taxi)
cat("\nTip amount summary:\n")
print(summary(sample_taxi$tip_amount))
cat("\nTip rate summary:\n")
print(summary(sample_taxi$tip_rate))

cat("\n=== Done ===\n")

# Optional: save for later
write_parquet(sample_taxi, file.path(data_dir, "sample_2024_credit.parquet"))
saveRDS(sample_taxi, file.path(data_dir, "sample_2024_credit.rds"))