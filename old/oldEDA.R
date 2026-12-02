library(arrow)
library(dplyr)

# Increase timeout so larger monthly files don't cut off at R's 60s default
options(timeout = 300)

year <- 2009
data_dir <- file.path(tempdir(), paste0("taxi_", year))
dir.create(data_dir, showWarnings = FALSE, recursive = TRUE)

# 1. Download all 12 monthly files into the temp folder (skips already-downloaded files)
for (m in 1:12) {
  fname <- sprintf("yellow_tripdata_%d-%02d.parquet", year, m)
  url <- paste0("https://huggingface.co/datasets/oddzilla/NY-Yellow-Cab-Taxi/resolve/main/", fname)
  dest <- file.path(data_dir, fname)
  
  if (!file.exists(dest)) {
    download.file(url, destfile = dest, mode = "wb", quiet = TRUE)
  }
}

# 2. Point Arrow at the folder (lazily stitches all 12 files together)
taxi <- open_dataset(data_dir)

# Inspect column names and types without loading data into RAM
glimpse(taxi)

# 3. Preview the first 10 rows
taxi_head <- taxi |>
  head(10) |>
  collect()
print(taxi_head)

# 4. Aggregate across all 12 months in Arrow before pulling into R
monthly_summary <- taxi |>
  group_by(Payment_Type) |>
  summarise(
    total_trips = n(),
    avg_distance = mean(Trip_Distance, na.rm = TRUE),
    avg_fare = mean(Fare_Amt, na.rm = TRUE)
  ) |>
  collect()

print(monthly_summary)