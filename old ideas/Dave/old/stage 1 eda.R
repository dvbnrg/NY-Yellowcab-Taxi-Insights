# DS 6306 - NYC Yellow Taxi Tips (2024 starter, hardened)

suppressPackageStartupMessages({
  library(arrow)
  library(dplyr)
  library(lubridate)
  library(readr)
})

# ---- 1. Config ----
cat("=== Stage 1: Config ===\n")
tax_year <- 2024
months <- sprintf("%02d", 1:3)          # Jan–Mar 2024
sample_n <- 200000L                     # exact final sample size
seed_val <- 42L
data_dir <- file.path(getwd(), "taxi_data")
base_url <- "https://huggingface.co/datasets/oddzilla/NY-Yellow-Cab-Taxi/resolve/main"
zone_url <- "https://d37ci6vzurychx.cloudfront.net/misc/taxi_zone_lookup.csv"

options(timeout = max(600, getOption("timeout")))
dir.create(data_dir, recursive = TRUE, showWarnings = FALSE)

cat("Year:", tax_year, "| Months:", paste(months, collapse = ", "), "\n")
cat("Target sample size:", sample_n, "\n")
cat("Data directory:", normalizePath(data_dir, mustWork = FALSE), "\n\n")

# ---- 2. Download monthly files (atomic write) ----
cat("=== Stage 2: Download files ===\n")
files <- sprintf("yellow_tripdata_%d-%s.parquet", tax_year, months)
urls <- paste0(base_url, "/", files)
dest_paths <- file.path(data_dir, files)

for (i in seq_along(urls)) {
  f <- dest_paths[i]
  tmp_f <- paste0(f, ".tmp")
  cat("  Checking", basename(f), "... ")

  if (file.exists(f) && file.info(f)$size > 0) {
    cat("already exists\n")
    next
  }

  cat("downloading\n")
  t0 <- Sys.time()
  status <- tryCatch(
    download.file(urls[i], tmp_f, mode = "wb", quiet = TRUE),
    error = function(e) 1L
  )

  if (identical(status, 0L) && file.exists(tmp_f) && file.info(tmp_f)$size > 0) {
    file.rename(tmp_f, f)
    elapsed <- round(as.numeric(difftime(Sys.time(), t0, units = "secs")), 1)
    cat("    Done in", elapsed, "sec\n")
  } else {
    if (file.exists(tmp_f)) unlink(tmp_f)
    stop("Failed to download ", urls[i])
  }
}
cat("Download stage complete.\n\n")

# ---- 3. Open Arrow dataset, prune columns, and filter ----
cat("=== Stage 3: Open dataset and filter ===\n")
needed_cols <- c(
  "tpep_pickup_datetime",
  "tpep_dropoff_datetime",
  "passenger_count",
  "trip_distance",
  "fare_amount",
  "tip_amount",
  "total_amount",
  "payment_type",
  "PULocationID",
  "DOLocationID"
)

t0 <- Sys.time()
ds <- open_dataset(dest_paths)

clean_taxi <- ds %>%
  select(any_of(needed_cols)) %>%
  filter(
    payment_type == 1,
    trip_distance > 0, trip_distance < 50,
    fare_amount > 0,
    tip_amount >= 0, tip_amount < 50,
    total_amount > 0,
    !is.na(passenger_count),
    passenger_count > 0, passenger_count <= 6,
    !is.na(PULocationID), !is.na(DOLocationID)
  ) %>%
  collect()

cat("Filter + collect finished in", round(as.numeric(difftime(Sys.time(), t0, units = "secs")), 1), "sec\n")
cat("Rows after Arrow filter:", nrow(clean_taxi), "\n\n")

# ---- 4. Engineer features & filter valid trip durations ----
cat("=== Stage 4: Feature engineering & duration filter ===\n")
t0 <- Sys.time()

featured_taxi <- clean_taxi %>%
  mutate(
    pickup = ymd_hms(tpep_pickup_datetime, tz = "America/New_York", quiet = TRUE),
    dropoff = ymd_hms(tpep_dropoff_datetime, tz = "America/New_York", quiet = TRUE),
    duration_min = as.numeric(difftime(dropoff, pickup, units = "mins"))
  ) %>%
  filter(
    !is.na(pickup),
    !is.na(dropoff),
    duration_min > 1,
    duration_min < 120
  ) %>%
  mutate(
    hour = hour(pickup),
    dow = wday(pickup, label = TRUE, abbr = TRUE),
    tip_rate = tip_amount / fare_amount
  )

rm(clean_taxi)
gc()

cat("Eligible rows after timestamp + duration filter:", nrow(featured_taxi), "\n")

# ---- 5. Sample to exact target size ----
cat("=== Stage 5: Sampling ===\n")
set.seed(seed_val)
sample_taxi <- featured_taxi %>%
  slice_sample(n = min(sample_n, nrow(featured_taxi)))

rm(featured_taxi)
gc()
cat("Final sampled rows:", nrow(sample_taxi), "\n\n")

# ---- 6. Zone lookup (cached) and joins ----
cat("=== Stage 6: Zone lookup and joins ===\n")
zone_cache <- file.path(data_dir, "taxi_zone_lookup.csv")
if (!file.exists(zone_cache)) {
  download.file(zone_url, zone_cache, mode = "wb", quiet = TRUE)
}

zones <- read_csv(zone_cache, show_col_types = FALSE)

pu_zones <- zones %>%
  transmute(
    PULocationID = LocationID,
    PUZone = Zone,
    PUBorough = Borough
  )

do_zones <- zones %>%
  transmute(
    DOLocationID = LocationID,
    DOZone = Zone,
    DOBorough = Borough
  )

t0 <- Sys.time()
sample_taxi <- sample_taxi %>%
  left_join(pu_zones, by = "PULocationID") %>%
  left_join(do_zones, by = "DOLocationID")
cat("Joins finished in", round(as.numeric(difftime(Sys.time(), t0, units = "secs")), 1), "sec\n\n")

# ---- 7. Checks & persistence ----
cat("=== Stage 7: Summary & save ===\n")
glimpse(sample_taxi)
cat("\nTip amount summary:\n")
print(summary(sample_taxi$tip_amount))
cat("\nTip rate summary:\n")
print(summary(sample_taxi$tip_rate))

write_parquet(sample_taxi, file.path(data_dir, "sample_2024_credit.parquet"))
saveRDS(sample_taxi, file.path(data_dir, "sample_2024_credit.rds"))
cat("\nSaved parquet and rds outputs to:", data_dir, "\n")