# DS 6306 - NYC Yellow Taxi tips (2024, credit card trips)
# Consolidates stages 1-8 (Shiny app, stage 9, left out for now). Run top to bottom with the working directory at the project root.

suppressPackageStartupMessages({
  library(arrow)
  library(dplyr)
  library(lubridate)
  library(ggplot2)
})

# ---- 0. Config ----
MONTHS   <- 1:12         # full year 2024
SAMPLE_N <- 200000
SEED     <- 42
AIRPORTS <- c(132, 138)  # JFK, LaGuardia
TIP_CAP  <- 25

data_dir    <- "taxi_data"
sample_path <- file.path(data_dir, sprintf("sample_2024_v2_m%02d-%02d.parquet", min(MONTHS), max(MONTHS)))
hf_url      <- "https://huggingface.co/datasets/oddzilla/NY-Yellow-Cab-Taxi/resolve/main"
zone_url    <- "https://d37ci6vzurychx.cloudfront.net/misc/taxi_zone_lookup.csv"

# ---- 1. Build the sample (skipped if already cached) ----
fetch <- function(url, dest) {
  if (!file.exists(dest)) {
	tmp <- paste0(dest, ".tmp")   # a failed download never leaves a half file behind
	stopifnot(download.file(url, tmp, mode = "wb") == 0)
	file.rename(tmp, dest)
  }
  dest
}

# one month at a time, so only one month of trips is ever in memory
sample_month <- function(m, n) {
  file <- sprintf("yellow_tripdata_2024-%02d.parquet", m)
  path <- fetch(file.path(hf_url, file), file.path(data_dir, file))
  message("Sampling ", file)
  gc()

  open_dataset(path) %>%
	select(tpep_pickup_datetime, tpep_dropoff_datetime, passenger_count, trip_distance,
		   fare_amount, tip_amount, total_amount, payment_type, PULocationID, DOLocationID) %>%
	filter(payment_type == 1,                     # card only: cash tips are not recorded
		   trip_distance > 0, trip_distance < 50,
		   fare_amount > 0, total_amount > 0,
		   tip_amount >= 0, tip_amount < 50,
		   passenger_count > 0, passenger_count <= 6,
		   !is.na(PULocationID), !is.na(DOLocationID)) %>%
	collect() %>%
	# TLC times are NYC clock times with no zone; read them as UTC so the computer's own
	# time zone cannot shift the hour
	mutate(pickup  = with_tz(tpep_pickup_datetime, "UTC"),
		   dropoff = with_tz(tpep_dropoff_datetime, "UTC"),
		   duration_min = as.numeric(difftime(dropoff, pickup, units = "mins"))) %>%
	filter(duration_min > 1, duration_min < 120) %>%
	slice_sample(n = n) %>%
	mutate(hour = hour(pickup), tip_rate = tip_amount / fare_amount)
}

# equal number of trips from each month (not weighted by monthly trip volume)
build_sample <- function() {
  dir.create(data_dir, showWarnings = FALSE)
  options(timeout = max(600, getOption("timeout")))

  zones <- read.csv(fetch(zone_url, file.path(data_dir, "taxi_zone_lookup.csv"))) %>%
	select(PULocationID = LocationID, PUBorough = Borough)

  set.seed(SEED)
  lapply(MONTHS, sample_month, n = ceiling(SAMPLE_N / length(MONTHS))) %>%
	bind_rows() %>%
	left_join(zones, by = "PULocationID") %>%
	write_parquet(sample_path)
}

if (!file.exists(sample_path)) build_sample()

# ---- 2. Features ----
taxi <- read_parquet(sample_path) %>%
  mutate(
	is_airport   = PULocationID %in% AIRPORTS,
	log_distance = log(pmax(trip_distance, 0.1)),
	hour_f       = factor(hour),
	pre_tip      = total_amount - tip_amount,   # bill before tip: fare, surcharges, tolls
	PUBorough    = factor(if_else(is.na(PUBorough) | PUBorough == "", "Unknown", as.character(PUBorough))),
	dist_bin     = cut(trip_distance, c(0, 1, 2, 5, 10, 20, Inf),
					   labels = c("0-1", "1-2", "2-5", "5-10", "10-20", "20+"))
  )

# leakage check: if total_amount left out the tip on some trips, pre_tip would give the tip away.
# Those trips would tend to show a pre-tip bill below the fare, so this should be (near) zero.
cat("Trips with pre_tip below fare:", sum(taxi$pre_tip < taxi$fare_amount - 0.01), "of", nrow(taxi), "\n")

# ---- 3. Insights ----
tip_summary <- function(df, ...) {
  df %>%
	group_by(...) %>%
	summarise(n = n(),
			  mean_tip      = mean(tip_amount),
			  median_tip    = median(tip_amount),
			  mean_rate     = mean(tip_rate),
			  weighted_rate = sum(tip_amount) / sum(fare_amount),
			  .groups = "drop")
}

by_airport <- tip_summary(taxi, is_airport)
by_dist    <- tip_summary(taxi, dist_bin)
by_hour    <- taxi %>%
  filter(PUBorough %in% c("Manhattan", "Queens", "Brooklyn")) %>%
  tip_summary(PUBorough, hour) %>%
  filter(n >= 100)

print(by_airport)
print(by_dist)
print(tip_summary(taxi, hour), n = 24)

rate_scale <- max(by_dist$mean_tip) / max(by_dist$mean_rate)
plots <- list(
  "Airport vs non-airport" =
	ggplot(taxi, aes(is_airport, tip_amount, fill = is_airport)) +
	geom_boxplot(outlier.alpha = 0.08, show.legend = FALSE) +
	coord_cartesian(ylim = c(0, 25)) +
	scale_x_discrete(labels = c("Non-airport", "Airport")) +
	labs(title = "Tip by pickup type", x = NULL, y = "Tip ($)"),
  "Distance" =
	ggplot(by_dist, aes(dist_bin)) +
	geom_col(aes(y = mean_tip), fill = "steelblue") +
	geom_line(aes(y = mean_rate * rate_scale, group = 1), colour = "darkred", linewidth = 1.1) +
	scale_y_continuous("Mean tip ($), bars",
					   sec.axis = sec_axis(~ . / rate_scale, name = "Mean tip rate, line")) +
	labs(title = "Longer trips: tip dollars vs tip rate", x = "Miles"),
  "Hour by borough" =
	ggplot(by_hour, aes(hour, mean_tip, colour = PUBorough)) +
	geom_line() +
	geom_point() +
	labs(title = "Mean tip by pickup hour (cells with n >= 100)", x = "Hour",
		 y = "Mean tip ($)", colour = "Borough")
)
for (p in plots) print(p + theme_minimal())

# ---- 4. Models ----
# 80/20 split, train on a capped tip, score against both capped and raw test tips
run_lm <- function(name, formula, data, cap = TIP_CAP, seed = SEED) {
  data <- na.omit(data[, all.vars(formula)])
  set.seed(seed)
  idx   <- sample(nrow(data), floor(0.8 * nrow(data)))
  train <- data[idx, ]
  test  <- data[-idx, ]
  if ("PUBorough" %in% names(data)) test <- test[test$PUBorough %in% train$PUBorough, ]

  train$tip_amount <- pmin(train$tip_amount, cap)
  fit  <- lm(formula, data = train)
  pred <- pmax(predict(fit, test), 0)   # a tip cannot be negative
  rmse <- function(y) sqrt(mean((y - pred)^2))
  mae  <- function(y) mean(abs(y - pred))
  capped <- pmin(test$tip_amount, cap)

  list(fit = fit,
	   scores = data.frame(model = name,
						   rmse_raw = rmse(test$tip_amount), mae_raw = mae(test$tip_amount),
						   rmse_capped = rmse(capped), mae_capped = mae(capped),
						   train_r2 = summary(fit)$r.squared))
}

f_base  <- tip_amount ~ log_distance + is_airport + hour + passenger_count + duration_min
f_rich  <- tip_amount ~ log_distance + is_airport + hour_f + PUBorough + passenger_count + duration_min
f_quad  <- tip_amount ~ poly(log_distance, 2, raw = TRUE) + is_airport + hour_f + PUBorough +
  passenger_count + duration_min
f_na    <- update(f_quad, . ~ . - is_airport)    # non-airport trips
f_fare  <- update(f_na, . ~ . + fare_amount)     # added after row 4 missed RMSE on raw test tips
f_final <- update(f_na, . ~ . + pre_tip)         # added after row 5 missed on some full-year splits

nonair <- filter(taxi, !is_airport)
final  <- run_lm("6. Final: non-airport + pre-tip total", f_final, nonair)
scores <- bind_rows(
  run_lm("1. Baseline", f_base, taxi, cap = Inf)$scores,
  run_lm("2. + hour factor, borough", f_rich, taxi, cap = Inf)$scores,
  run_lm("3. + quadratic distance", f_quad, taxi)$scores,
  run_lm("4. Non-airport only", f_na, nonair)$scores,
  run_lm("5. Non-airport + fare", f_fare, nonair)$scores,
  final$scores
) %>% arrange(model)

cat("\nTarget: RMSE <= 2, MAE <= 1.5\n")
print(scores, digits = 4)

# does the result depend on the split? test error on raw tips over ten 80/20 splits
split_check <- function(formula) {
  bind_rows(lapply(1:10, function(s) run_lm("", formula, nonair, seed = s)$scores))
}
candidates <- list("5. + fare" = f_fare, "6. + pre-tip total" = f_final)
for (label in names(candidates)) {
  cat("\n", label, ": ten-split test error\n", sep = "")
  print(summary(split_check(candidates[[label]])[, c("rmse_raw", "mae_raw")]))
}

# ---- 5. Diagnostics (final model) ----
set.seed(SEED)
diag_df <- data.frame(fitted = fitted(final$fit), resid = residuals(final$fit)) %>%
  slice_sample(n = 25000)

p_resid <- ggplot(diag_df, aes(fitted, resid)) +
  geom_point(alpha = 0.15, size = 0.6) +
  geom_hline(yintercept = 0, colour = "firebrick") +
  geom_smooth(method = "gam", formula = y ~ s(x, bs = "cs"), se = FALSE) +
  labs(title = "Residuals vs fitted (25k sample)", x = "Fitted ($)", y = "Residual ($)")
p_qq <- ggplot(diag_df, aes(sample = resid)) +
  geom_qq(alpha = 0.25, size = 0.7) +
  geom_qq_line(colour = "firebrick") +
  labs(title = "Residual Q-Q (25k sample)", x = "Theoretical", y = "Sample")

print(p_resid + theme_minimal())
print(p_qq + theme_minimal())
print(car::vif(final$fit, type = "terms"))
print(summary(final$fit))