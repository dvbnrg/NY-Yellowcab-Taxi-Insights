# DS6306 Final Project
# Author: Bronson Pada
# NYC Taxi Zero-Dollar Tip Logistic Regression
# Full 2024 Dataset - All 12 Months

library(DBI)
library(duckdb)

# STEP 1: Verify all 12 monthly datasets

data_dir <- "C:/Users/brons/Downloads"

bronson_files <- file.path(
  data_dir,
  sprintf("yellow_tripdata_2024-%02d.parquet", 1:12)
)

file_check <- data.frame(
  Month = month.name,
  Exists = file.exists(bronson_files),
  Size_MB = round(file.info(bronson_files)$size / 1024^2, 2)
)

print(file_check)

stopifnot(all(file_check$Exists))
stopifnot(all(file_check$Size_MB > 0))

cat("Monthly files verified:", length(bronson_files), "\n")

# STEP 2: Establish independent DuckDB connection

library(DBI)
library(duckdb)

bronson_con <- DBI::dbConnect(
  duckdb::duckdb(),
  dbdir = file.path(data_dir, "Bronson_Taxi_2024.duckdb")
)

DBI::dbExecute(bronson_con, "SET memory_limit = '1GB'")
DBI::dbExecute(bronson_con, "SET threads = 2")

DBI::dbIsValid(bronson_con)

# STEP 3: Count all 2024 taxi records - NO SAMPLING

monthly_counts <- do.call(
  rbind,
  lapply(seq_along(bronson_files), function(i) {
    
    file_sql <- DBI::dbQuoteString(
      bronson_con,
      bronson_files[i]
    )
    
    query <- paste0(
      "SELECT COUNT(*) AS total_trips ",
      "FROM read_parquet(", file_sql, ")"
    )
    
    result <- DBI::dbGetQuery(bronson_con, query)
    
    data.frame(
      Month = month.name[i],
      Total_Trips = as.numeric(result$total_trips)
    )
  })
)

print(monthly_counts)

total_raw_trips <- sum(monthly_counts$Total_Trips)

cat(
  "TOTAL 2024 NYC TAXI TRIPS:",
  format(total_raw_trips, big.mark = ","),
  "\n"
)

# STEP 4: Combine all 12 monthly datasets

file_list_sql <- paste(
  DBI::dbQuoteString(bronson_con, bronson_files),
  collapse = ", "
)

DBI::dbExecute(
  bronson_con,
  paste0(
    "CREATE OR REPLACE VIEW taxi_2024 AS ",
    "SELECT * FROM read_parquet([",
    file_list_sql,
    "], union_by_name = true)"
  )
)

# Verify combined record count

combined_count <- DBI::dbGetQuery(
  bronson_con,
  "SELECT COUNT(*) AS total_trips FROM taxi_2024"
)

print(combined_count)

stopifnot(
  as.numeric(combined_count$total_trips) == total_raw_trips
)

# Identify available variables

taxi_schema <- DBI::dbGetQuery(
  bronson_con,
  "DESCRIBE taxi_2024"
)

print(taxi_schema)

# STEP 5: Verify population and available variables

print(combined_count)

print(taxi_schema[, c("column_name", "column_type")])

# Audit payment types and zero-dollar tips

payment_audit <- DBI::dbGetQuery(
  bronson_con,
  "
  SELECT
    payment_type,
    COUNT(*) AS total_trips,
    COUNT(*) FILTER (
      WHERE tip_amount = 0
    ) AS zero_tips,
    COUNT(*) FILTER (
      WHERE tip_amount > 0
    ) AS positive_tips,
    COUNT(*) FILTER (
      WHERE tip_amount < 0
    ) AS negative_tips,
    COUNT(*) FILTER (
      WHERE tip_amount IS NULL
    ) AS missing_tips,
    ROUND(
      100.0 * COUNT(*) FILTER (
        WHERE tip_amount = 0
      ) / COUNT(*), 2
    ) AS zero_tip_pct
  FROM taxi_2024
  GROUP BY payment_type
  ORDER BY payment_type
  "
)

print(payment_audit)

View(payment_audit)

# STEP 6: Create eligible logistic regression dataset

DBI::dbExecute(
  bronson_con,
  "
  CREATE OR REPLACE VIEW taxi_logistic AS
  SELECT
    CASE
      WHEN tip_amount = 0 THEN 1
      ELSE 0
    END AS zero_tip,

    trip_distance,
    fare_amount,
    passenger_count,

    DATE_DIFF(
      'second',
      tpep_pickup_datetime,
      tpep_dropoff_datetime
    ) / 60.0 AS trip_duration,

    EXTRACT(HOUR FROM tpep_pickup_datetime)
      AS pickup_hour,

    EXTRACT(DOW FROM tpep_pickup_datetime)
      AS day_of_week,

    EXTRACT(MONTH FROM tpep_pickup_datetime)
      AS pickup_month,

    CASE
      WHEN PULocationID IN (1, 132, 138)
        OR DOLocationID IN (1, 132, 138)
      THEN 1
      ELSE 0
    END AS airport_trip

  FROM taxi_2024

  WHERE payment_type = 1
    AND tip_amount >= 0
    AND isfinite(tip_amount)
    AND fare_amount > 0
    AND isfinite(fare_amount)
    AND trip_distance > 0
    AND isfinite(trip_distance)
    AND passenger_count BETWEEN 1 AND 6
    AND PULocationID IS NOT NULL
    AND DOLocationID IS NOT NULL
    AND tpep_dropoff_datetime > tpep_pickup_datetime
    AND tpep_pickup_datetime >= '2024-01-01'
    AND tpep_pickup_datetime < '2025-01-01'
  "
)

# Verify eligible modeling population

eligible_audit <- DBI::dbGetQuery(
  bronson_con,
  "
  SELECT
    COUNT(*) AS eligible_trips,
    SUM(zero_tip) AS zero_tip_trips,
    SUM(1 - zero_tip) AS positive_tip_trips,
    ROUND(100.0 * AVG(zero_tip), 4)
      AS zero_tip_pct
  FROM taxi_logistic
  "
)

print(eligible_audit)

View(eligible_audit)

# STEP 7: Verify monthly modeling population

monthly_logistic_audit <- DBI::dbGetQuery(
  bronson_con,
  "
  SELECT
    pickup_month,
    COUNT(*) AS eligible_trips,
    SUM(zero_tip) AS zero_tips,
    SUM(1 - zero_tip) AS positive_tips,
    ROUND(100.0 * AVG(zero_tip), 4)
      AS zero_tip_pct
  FROM taxi_logistic
  GROUP BY pickup_month
  ORDER BY pickup_month
  "
)

print(monthly_logistic_audit)

stopifnot(
  identical(
    as.integer(monthly_logistic_audit$pickup_month),
    1:12
  )
)

stopifnot(
  sum(as.numeric(monthly_logistic_audit$eligible_trips)) ==
    as.numeric(eligible_audit$eligible_trips)
)

View(monthly_logistic_audit)

# STEP 8: Chronological dataset allocation

split_audit <- DBI::dbGetQuery(
  bronson_con,
  "
  SELECT
    CASE
      WHEN pickup_month BETWEEN 1 AND 9
        THEN '1. Training'
      WHEN pickup_month = 10
        THEN '2. Validation'
      ELSE '3. Testing'
    END AS dataset,

    COUNT(*) AS total_trips,
    SUM(zero_tip) AS zero_tips,
    SUM(1 - zero_tip) AS positive_tips,

    ROUND(100.0 * AVG(zero_tip), 4)
      AS zero_tip_pct

  FROM taxi_logistic
  GROUP BY dataset
  ORDER BY dataset
  "
)

print(split_audit)

stopifnot(
  sum(as.numeric(split_audit$total_trips)) ==
    as.numeric(eligible_audit$eligible_trips)
)

View(split_audit)

# STEP 9: Monthly zero-dollar tipping visualization

library(ggplot2)

zero_tip_monthly_plot <- ggplot(
  monthly_logistic_audit,
  aes(x = pickup_month, y = zero_tip_pct)
) +
  geom_line(color = "steelblue", linewidth = 1.2) +
  geom_point(color = "steelblue", size = 3) +
  geom_text(
    aes(label = sprintf("%.2f%%", zero_tip_pct)),
    vjust = -1,
    size = 3.5
  ) +
  geom_hline(
    yintercept = 5.6058,
    linetype = "dashed",
    color = "red"
  ) +
  scale_x_continuous(
    breaks = 1:12,
    labels = month.abb
  ) +
  scale_y_continuous(
    limits = c(4, 8)
  ) +
  labs(
    title = "NYC Taxi Zero-Dollar Tipping Trends",
    subtitle = "2024 | 29.87 Million Eligible Trips",
    x = "Month",
    y = "Zero-Dollar Tips (%)",
    caption = "Red dashed line: annual rate of 5.61%"
  ) +
  theme_minimal(base_size = 14)

print(zero_tip_monthly_plot)

# STEP 9A: Export visualization for PowerPoint

ggsave(
  filename = "NYC_2024_Zero_Tip_Monthly.png",
  plot = zero_tip_monthly_plot,
  path = data_dir,
  width = 12,
  height = 6,
  dpi = 300,
  bg = "white"
)

# STEP 10: Verify available predictor variables

logistic_schema <- DBI::dbGetQuery(
  bronson_con,
  "DESCRIBE taxi_logistic"
)

print(
  logistic_schema[, c("column_name", "column_type")]
)

View(logistic_schema)

# STEP 11: Final predictor data-quality audit

predictor_audit <- DBI::dbGetQuery(
  bronson_con,
  "
  SELECT
    COUNT(*) AS total_records,
    COUNT(*) - COUNT(zero_tip) AS missing_target,
    COUNT(*) - COUNT(trip_distance) AS missing_distance,
    COUNT(*) - COUNT(fare_amount) AS missing_fare,
    COUNT(*) - COUNT(passenger_count) AS missing_passengers,
    COUNT(*) - COUNT(trip_duration) AS missing_duration,
    COUNT(*) - COUNT(pickup_hour) AS missing_hour,
    COUNT(*) - COUNT(day_of_week) AS missing_day,
    COUNT(*) - COUNT(pickup_month) AS missing_month,
    COUNT(*) - COUNT(airport_trip) AS missing_airport
  FROM taxi_logistic
  "
)

print(predictor_audit)
View(predictor_audit)

stopifnot(
  all(as.numeric(predictor_audit[1, -1]) == 0)
)

# STEP 12: Create logistic regression features

DBI::dbExecute(
  bronson_con,
  "
  CREATE OR REPLACE VIEW bronson_model_features AS

  SELECT
    zero_tip,
    trip_distance,
    fare_amount,
    passenger_count,
    trip_duration,
    airport_trip,
    pickup_month,

    SIN(2 * PI() * pickup_hour / 24) AS hour_sin,
    COS(2 * PI() * pickup_hour / 24) AS hour_cos,

    SIN(2 * PI() * day_of_week / 7) AS day_sin,
    COS(2 * PI() * day_of_week / 7) AS day_cos,

    SIN(2 * PI() * (pickup_month - 1) / 12) AS month_sin,
    COS(2 * PI() * (pickup_month - 1) / 12) AS month_cos

  FROM taxi_logistic
  "
)

feature_check <- DBI::dbGetQuery(
  bronson_con,
  "
  SELECT COUNT(*) AS total_records
  FROM bronson_model_features
  "
)

print(feature_check)

stopifnot(
  as.numeric(feature_check$total_records) ==
    29874316
)

# STEP 12A: Verify numerical validity

numeric_audit <- DBI::dbGetQuery(
  bronson_con,
  "
  SELECT
    COUNT(*) AS total_records,

    COUNT(*) FILTER (
      WHERE NOT isfinite(trip_distance)
      OR NOT isfinite(fare_amount)
      OR NOT isfinite(trip_duration)
    ) AS nonfinite_values,

    COUNT(*) FILTER (
      WHERE zero_tip NOT IN (0, 1)
      OR airport_trip NOT IN (0, 1)
    ) AS invalid_binary_values,

    COUNT(*) FILTER (
      WHERE pickup_hour NOT BETWEEN 0 AND 23
      OR pickup_month NOT BETWEEN 1 AND 12
      OR day_of_week NOT BETWEEN 0 AND 6
    ) AS invalid_time_values

  FROM taxi_logistic
  "
)

print(numeric_audit)

View(numeric_audit)

stopifnot(
  all(as.numeric(numeric_audit[1, -1]) == 0)
)

# STEP 13A: Install large-scale regression package

options(timeout = 300)

options(repos = c(
  CRAN = "https://cran.rstudio.com"
))

if (!requireNamespace("biglm", quietly = TRUE)) {
  install.packages(
    "biglm",
    type = "binary",
    method = "libcurl"
  )
}

library(biglm)
library(DBI)
library(duckdb)

cat("Biglm package version:",
    as.character(packageVersion("biglm")), "\n")

cat("DuckDB connection active:",
    DBI::dbIsValid(bronson_con), "\n")

# STEP 13B: Verify engineered model variables

model_feature_schema <- DBI::dbGetQuery(
  bronson_con,
  "DESCRIBE bronson_model_features"
)

print(model_feature_schema)

View(model_feature_schema)

cat(
  "Total model variables:",
  nrow(model_feature_schema),
  "\n"
)

# STEP 14B: Define logistic regression formula

bronson_formula <- zero_tip ~
  trip_distance +
  fare_amount +
  passenger_count +
  trip_duration +
  airport_trip +
  hour_sin +
  hour_cos +
  day_sin +
  day_cos +
  month_sin +
  month_cos

print(bronson_formula)

stopifnot(
  all(all.vars(bronson_formula) %in%
        model_feature_schema$column_name)
)

# STEP 14C: Create full training dataset

DBI::dbExecute(
  bronson_con,
  "
  CREATE OR REPLACE VIEW bronson_train AS
  SELECT *
  FROM bronson_model_features
  WHERE pickup_month BETWEEN 1 AND 9
  "
)

training_check <- DBI::dbGetQuery(
  bronson_con,
  "
  SELECT
    COUNT(*) AS training_records,
    SUM(zero_tip) AS zero_tips,
    SUM(1 - zero_tip) AS positive_tips
  FROM bronson_train
  "
)

print(training_check)

View(training_check)

stopifnot(
  as.numeric(training_check$training_records) ==
    21714145
)

# STEP 15A: Corrected full-scale logistic regression

library(DBI)
library(duckdb)
library(biglm)

stopifnot(DBI::dbIsValid(bronson_con))

# Configure batch size
bronson_batch_size <- 100000

# Create database batch reader
bronson_reader <- local({
  
  result <- NULL
  pass <- 0
  rows_read <- 0
  
  function(reset = FALSE) {
    
    if (reset) {
      
      if (!is.null(result)) {
        if (DBI::dbIsValid(result)) {
          DBI::dbClearResult(result)
        }
      }
      
      result <<- DBI::dbSendQuery(
        bronson_con,
        "SELECT * FROM bronson_train"
      )
      
      pass <<- pass + 1
      rows_read <<- 0
      
      cat("\nStarting data pass:", pass, "\n")
      
      return(invisible(NULL))
    }
    
    if (is.null(result)) {
      return(NULL)
    }
    
    batch <- DBI::dbFetch(
      result,
      n = bronson_batch_size
    )
    
    if (nrow(batch) == 0) {
      
      DBI::dbClearResult(result)
      result <<- NULL
      
      cat("Completed data pass:", pass,
          "| Records:", rows_read, "\n")
      
      stopifnot(rows_read == 21714145)
      
      return(NULL)
    }
    
    rows_read <<- rows_read + nrow(batch)
    
    batch[] <- lapply(batch, as.numeric)
    
    return(batch)
  }
})

# Start model training
bronson_start_time <- Sys.time()

cat("Starting full-scale logistic regression...\n")

bronson_logistic_model <- biglm::bigglm(
  formula = bronson_formula,
  data = bronson_reader,
  family = binomial(link = "logit"),
  maxit = 25,
  tolerance = 1e-7,
  quiet = FALSE
)

# Record training time
bronson_end_time <- Sys.time()

cat("\nModel training finished.\n")

print(
  difftime(
    bronson_end_time,
    bronson_start_time,
    units = "mins"
  )
)

# Display model results
summary(bronson_logistic_model)

cat("Model converged:",
    bronson_logistic_model$converged, "\n")

cat("Training observations:",
    bronson_logistic_model$n, "\n")

# STEP 15B: Calculate logistic regression odds ratios

bronson_coef <- coef(bronson_logistic_model)

bronson_se <- sqrt(
  diag(vcov(bronson_logistic_model))
)

bronson_odds_ratios <- data.frame(
  Predictor = names(bronson_coef),
  
  Coefficient = as.numeric(bronson_coef),
  
  Standard_Error = as.numeric(bronson_se),
  
  Odds_Ratio = exp(bronson_coef),
  
  Lower_95_CI = exp(
    bronson_coef - 1.96 * bronson_se
  ),
  
  Upper_95_CI = exp(
    bronson_coef + 1.96 * bronson_se
  ),
  
  Percent_Change_Odds = 
    (exp(bronson_coef) - 1) * 100,
  
  P_Value = 2 * pnorm(
    -abs(bronson_coef / bronson_se)
  )
)

rownames(bronson_odds_ratios) <- NULL

print(bronson_odds_ratios, digits = 6)

View(bronson_odds_ratios)

# STEP 15B: Calculate logistic regression odds ratios

bronson_coef <- coef(bronson_logistic_model)

bronson_se <- sqrt(diag(vcov(bronson_logistic_model)))

bronson_odds_ratios <- data.frame(
  Predictor = names(bronson_coef),
  Coefficient = as.numeric(bronson_coef),
  Odds_Ratio = exp(bronson_coef),
  Lower_95_CI = exp(bronson_coef - 1.96 * bronson_se),
  Upper_95_CI = exp(bronson_coef + 1.96 * bronson_se),
  Odds_Change_Pct = (exp(bronson_coef) - 1) * 100
)

print(bronson_odds_ratios, digits = 5)

View(bronson_odds_ratios)

# STEP 16A: Multicollinearity assessment (VIF)

# Extract independent variables from model formula
bronson_predictors <- all.vars(bronson_formula)[-1]

# Generate SQL correlation expressions
bronson_cor_sql <- unlist(
  lapply(bronson_predictors, function(x) {
    sapply(bronson_predictors, function(y) {
      paste0(
        "CORR(", x, ", ", y, ")"
      )
    })
  })
)

# Calculate correlations directly in DuckDB
bronson_cor_result <- DBI::dbGetQuery(
  bronson_con,
  paste0(
    "SELECT ",
    paste(bronson_cor_sql, collapse = ", "),
    " FROM bronson_train"
  )
)

# Construct predictor correlation matrix
bronson_cor_matrix <- matrix(
  as.numeric(unlist(bronson_cor_result)),
  nrow = length(bronson_predictors),
  ncol = length(bronson_predictors),
  dimnames = list(
    bronson_predictors,
    bronson_predictors
  )
)

# Calculate variance inflation factors
bronson_vif <- data.frame(
  Predictor = bronson_predictors,
  VIF = diag(solve(bronson_cor_matrix))
)

# Classify multicollinearity severity
bronson_vif$Assessment <- ifelse(
  bronson_vif$VIF >= 10,
  "High",
  ifelse(
    bronson_vif$VIF >= 5,
    "Moderate",
    "Acceptable"
  )
)

# Sort from highest to lowest VIF
bronson_vif <- bronson_vif[
  order(-bronson_vif$VIF),
]

print(bronson_vif)

View(bronson_vif)


# STEP 17A: Create out-of-sample validation dataset

DBI::dbExecute(
  bronson_con,
  "
  CREATE OR REPLACE VIEW bronson_validation AS
  SELECT *
  FROM bronson_model_features
  WHERE pickup_month = 10
  "
)

# Verify validation population

bronson_validation_check <- DBI::dbGetQuery(
  bronson_con,
  "
  SELECT
    COUNT(*) AS validation_records,
    SUM(zero_tip) AS zero_tips,
    SUM(1 - zero_tip) AS positive_tips,
    ROUND(100.0 * AVG(zero_tip), 4)
      AS zero_tip_pct
  FROM bronson_validation
  "
)

print(bronson_validation_check)

View(bronson_validation_check)

# Confirm expected validation population

stopifnot(
  as.numeric(
    bronson_validation_check$validation_records
  ) == 2800391
)

# STEP 17B: Generate validation predicted probabilities

# Extract trained model coefficients
bronson_beta <- coef(bronson_logistic_model)

# Verify coefficients
stopifnot(all(is.finite(bronson_beta)))

# Generate SQL linear predictor
bronson_linear_sql <- paste(
  sprintf("%.17g", bronson_beta["(Intercept)"]),
  paste(
    sprintf(
      "(%.17g * %s)",
      bronson_beta[-1],
      names(bronson_beta)[-1]
    ),
    collapse = " + "
  ),
  sep = " + "
)

# Generate predicted probabilities in DuckDB
DBI::dbExecute(
  bronson_con,
  paste0(
    "
    CREATE OR REPLACE VIEW bronson_validation_predictions AS
    SELECT
      zero_tip,
      1.0 / (1.0 + EXP(-GREATEST(-700.0,
        LEAST(700.0, linear_predictor))))
        AS predicted_probability
    FROM (
      SELECT
        zero_tip,
        ", bronson_linear_sql, "
          AS linear_predictor
      FROM bronson_validation
    ) AS scored
    "
  )
)

# Audit predicted probabilities
bronson_prediction_audit <- DBI::dbGetQuery(
  bronson_con,
  "
  SELECT
    COUNT(*) AS total_predictions,
    MIN(predicted_probability) AS min_probability,
    MAX(predicted_probability) AS max_probability,
    AVG(predicted_probability) AS mean_probability,
    AVG(zero_tip) AS actual_zero_tip_rate,
    COUNT(*) FILTER (
      WHERE predicted_probability IS NULL
      OR NOT isfinite(predicted_probability)
      OR predicted_probability < 0
      OR predicted_probability > 1
    ) AS invalid_predictions
  FROM bronson_validation_predictions
  "
)

print(bronson_prediction_audit)

View(bronson_prediction_audit)

# Verify prediction integrity
stopifnot(
  as.numeric(
    bronson_prediction_audit$total_predictions
  ) == 2800391,
  as.numeric(
    bronson_prediction_audit$invalid_predictions
  ) == 0
)

# STEP 18A: Calculate validation ROC and AUC

# Generate ROC coordinates directly in DuckDB

bronson_roc <- DBI::dbGetQuery(
  bronson_con,
  "
  WITH grouped_scores AS (
    SELECT
      predicted_probability AS threshold,
      SUM(zero_tip) AS positives,
      SUM(1 - zero_tip) AS negatives
    FROM bronson_validation_predictions
    GROUP BY predicted_probability
  ),
  cumulative_scores AS (
    SELECT
      threshold,
      SUM(positives) OVER (
        ORDER BY threshold DESC
        ROWS UNBOUNDED PRECEDING
      ) AS tp,
      SUM(negatives) OVER (
        ORDER BY threshold DESC
        ROWS UNBOUNDED PRECEDING
      ) AS fp,
      SUM(positives) OVER () AS total_positive,
      SUM(negatives) OVER () AS total_negative
    FROM grouped_scores
  )
  SELECT
    threshold,
    CAST(tp AS DOUBLE) / total_positive AS tpr,
    CAST(fp AS DOUBLE) / total_negative AS fpr
  FROM cumulative_scores
  ORDER BY threshold DESC
  "
)

# Add ROC starting point

bronson_roc <- rbind(
  data.frame(
    threshold = Inf,
    tpr = 0,
    fpr = 0
  ),
  bronson_roc
)

# Calculate AUC using trapezoidal integration

bronson_auc <- sum(
  diff(bronson_roc$fpr) *
    (
      head(bronson_roc$tpr, -1) +
        tail(bronson_roc$tpr, -1)
    ) / 2
)

cat(
  "Validation ROC AUC:",
  round(bronson_auc, 6),
  "\n"
)

stopifnot(
  is.finite(bronson_auc),
  bronson_auc >= 0,
  bronson_auc <= 1
)

# STEP 18B: Generate ROC visualization (Corrected)

# Reset graphics devices
graphics.off()

# Confirm AUC result
cat("Validation ROC AUC:",
    round(bronson_auc, 6), "\n")

# Reduce plotting points for rendering efficiency
roc_index <- unique(round(seq(
  1,
  nrow(bronson_roc),
  length.out = min(10000, nrow(bronson_roc))
)))

bronson_roc_display <- bronson_roc[roc_index, ]

# Generate ROC curve
plot(
  bronson_roc_display$fpr,
  bronson_roc_display$tpr,
  type = "l",
  col = "steelblue",
  lwd = 3,
  xlim = c(0, 1),
  ylim = c(0, 1),
  xlab = "False Positive Rate",
  ylab = "True Positive Rate",
  main = "NYC Taxi Zero-Tip Logistic Regression",
  sub = paste(
    "October 2024 Validation | AUC =",
    round(bronson_auc, 4)
  ),
  asp = 1
)

# Add random classifier reference line
abline(
  a = 0,
  b = 1,
  col = "red",
  lty = 2,
  lwd = 2
)

grid()

legend(
  "bottomright",
  legend = c(
    paste("Logistic Model AUC:",
          round(bronson_auc, 4)),
    "Random Classifier"
  ),
  col = c("steelblue", "red"),
  lty = c(1, 2),
  lwd = c(3, 2),
  bty = "n"
)

# STEP 18C: Final ROC visualization

plot(
  bronson_roc_display$fpr,
  bronson_roc_display$tpr,
  type = "l",
  col = "steelblue",
  lwd = 3,
  xlim = c(0, 1),
  ylim = c(0, 1),
  xaxs = "i",
  yaxs = "i",
  xlab = "False Positive Rate",
  ylab = "True Positive Rate",
  main = "NYC Taxi Zero-Tip Logistic Regression",
  sub = paste0(
    "October 2024 Validation | AUC = ",
    sprintf("%.4f", bronson_auc)
  )
)

grid()

abline(
  a = 0,
  b = 1,
  col = "red",
  lty = 2,
  lwd = 2
)

legend(
  "bottomright",
  legend = c(
    paste0("Logistic Model AUC: ",
           sprintf("%.4f", bronson_auc)),
    "Random Classifier"
  ),
  col = c("steelblue", "red"),
  lty = c(1, 2),
  lwd = c(3, 2),
  bty = "n",
  cex = 0.85
)

# STEP 19A: Precision-Recall Analysis

# Validation population
bronson_total_positive <- 151628
bronson_total_negative <- 2648763

# Reuse existing ROC results
bronson_pr <- data.frame(
  recall = bronson_roc$tpr,
  tp = bronson_roc$tpr * bronson_total_positive,
  fp = bronson_roc$fpr * bronson_total_negative
)

# Calculate precision
bronson_pr$precision <- with(
  bronson_pr,
  ifelse(tp + fp > 0, tp / (tp + fp), 1)
)

# Sort by recall
bronson_pr <- bronson_pr[
  order(bronson_pr$recall), 
]

# Calculate baseline precision
bronson_pr_baseline <-
  bronson_total_positive /
  (bronson_total_positive + bronson_total_negative)

# Calculate trapezoidal PR AUC
bronson_pr_auc <- sum(
  diff(bronson_pr$recall) *
    (
      head(bronson_pr$precision, -1) +
        tail(bronson_pr$precision, -1)
    ) / 2
)

# Display results
cat("Precision-Recall AUC:",
    round(bronson_pr_auc, 6), "\n")

cat("Baseline Precision:",
    round(bronson_pr_baseline, 6), "\n")

cat("PR AUC Lift:",
    round(bronson_pr_auc /
            bronson_pr_baseline, 4), "\n")

# STEP 19B: Precision-Recall Visualization

# Reset graphics device
graphics.off()

# Reduce plotting points for efficiency
pr_index <- unique(round(seq(
  1,
  nrow(bronson_pr),
  length.out = min(10000, nrow(bronson_pr))
)))

bronson_pr_display <- bronson_pr[pr_index, ]

# Configure plot margins
par(mar = c(5, 5, 4, 2))

# Generate Precision-Recall curve
plot(
  bronson_pr_display$recall,
  bronson_pr_display$precision,
  type = "l",
  col = "steelblue",
  lwd = 3,
  xlim = c(0, 1),
  ylim = c(0, 1),
  xaxs = "i",
  yaxs = "i",
  xlab = "Recall",
  ylab = "Precision",
  main = "NYC Taxi Zero-Tip Precision-Recall Curve",
  sub = paste0(
    "October 2024 Validation | PR AUC = ",
    sprintf("%.4f", bronson_pr_auc)
  )
)

grid()

# Random classifier baseline
abline(
  h = bronson_pr_baseline,
  col = "red",
  lty = 2,
  lwd = 2
)

# Add legend
legend(
  "topright",
  legend = c(
    paste0("Model PR AUC: ",
           sprintf("%.4f", bronson_pr_auc)),
    paste0("Baseline: ",
           sprintf("%.4f", bronson_pr_baseline))
  ),
  col = c("steelblue", "red"),
  lty = c(1, 2),
  lwd = c(3, 2),
  bty = "n",
  cex = 0.85
)

# STEP 20A: Classification Threshold Optimization

# Define candidate probability thresholds
bronson_thresholds <- sort(unique(c(
  seq(0.01, 0.20, by = 0.005),
  0.25, 0.30, 0.40, 0.50
)))

# Evaluate each threshold using DuckDB
bronson_threshold_results <- do.call(
  rbind,
  lapply(bronson_thresholds, function(t) {
    
    result <- DBI::dbGetQuery(
      bronson_con,
      sprintf("
        SELECT
          SUM(CASE WHEN zero_tip = 1
            AND predicted_probability >= %.8f
            THEN 1 ELSE 0 END) AS TP,

          SUM(CASE WHEN zero_tip = 0
            AND predicted_probability >= %.8f
            THEN 1 ELSE 0 END) AS FP,

          SUM(CASE WHEN zero_tip = 0
            AND predicted_probability < %.8f
            THEN 1 ELSE 0 END) AS TN,

          SUM(CASE WHEN zero_tip = 1
            AND predicted_probability < %.8f
            THEN 1 ELSE 0 END) AS FN

        FROM bronson_validation_predictions
      ", t, t, t, t)
    )
    
    data.frame(
      Threshold = t,
      TP = as.numeric(result$TP),
      FP = as.numeric(result$FP),
      TN = as.numeric(result$TN),
      FN = as.numeric(result$FN)
    )
  })
)

# Calculate classification performance metrics
with(bronson_threshold_results, {
  
  bronson_threshold_results$Accuracy <<-
    (TP + TN) / (TP + TN + FP + FN)
  
  bronson_threshold_results$Precision <<-
    ifelse(TP + FP > 0, TP / (TP + FP), 0)
  
  bronson_threshold_results$Recall <<-
    TP / (TP + FN)
  
  bronson_threshold_results$Specificity <<-
    TN / (TN + FP)
  
  bronson_threshold_results$F1 <<-
    ifelse(
      2 * TP + FP + FN > 0,
      2 * TP / (2 * TP + FP + FN),
      0
    )
})

# Calculate balanced accuracy
bronson_threshold_results$Balanced_Accuracy <-
  (bronson_threshold_results$Recall +
     bronson_threshold_results$Specificity) / 2

# Rank thresholds by F1 score
bronson_threshold_results <-
  bronson_threshold_results[
    order(-bronson_threshold_results$F1),
  ]

# Display top 10 thresholds
print(head(bronson_threshold_results, 10))

View(bronson_threshold_results)

# Identify optimal candidate threshold
bronson_best_threshold <-
  bronson_threshold_results$Threshold[1]

cat(
  "Optimal F1 Threshold:",
  bronson_best_threshold,
  "\n"
)

cat(
  "Maximum F1 Score:",
  round(bronson_threshold_results$F1[1], 6),
  "\n"
)

# STEP 21A: Generate Optimized Confusion Matrix

# Extract best-performing threshold results
bronson_best_result <- bronson_threshold_results[1, ]

# Construct confusion matrix
bronson_confusion_matrix <- matrix(
  c(
    bronson_best_result$TN,
    bronson_best_result$FP,
    bronson_best_result$FN,
    bronson_best_result$TP
  ),
  nrow = 2,
  byrow = TRUE,
  dimnames = list(
    Actual = c("Positive Tip", "Zero Tip"),
    Predicted = c("Positive Tip", "Zero Tip")
  )
)

# Display confusion matrix
print(bronson_confusion_matrix)

# Include row and column totals
print(addmargins(bronson_confusion_matrix))

# Confirm total validation observations
stopifnot(
  sum(bronson_confusion_matrix) == 2800391
)

# Display selected classification threshold
cat(
  "Selected Threshold:",
  bronson_best_threshold,
  "\n"
)

View(as.data.frame.matrix(bronson_confusion_matrix))

# STEP 21B: Confusion Matrix Heatmap

# Calculate row-normalized percentages
bronson_cm_pct <- prop.table(
  bronson_confusion_matrix,
  margin = 1
) * 100

# Define heatmap colors
bronson_cm_colors <- matrix(
  c(
    "steelblue4", "mistyrose",
    "mistyrose", "lightblue"
  ),
  nrow = 2,
  byrow = TRUE
)

# Set plot margins
par(mar = c(6, 7, 5, 2))

# Create empty plotting area
plot(
  NA,
  xlim = c(0, 2),
  ylim = c(0, 2),
  xaxs = "i",
  yaxs = "i",
  axes = FALSE,
  xlab = "",
  ylab = "",
  main = "NYC Taxi Zero-Tip Confusion Matrix"
)

# Define cell descriptions
bronson_cm_labels <- matrix(
  c(
    "True Negative", "False Positive",
    "False Negative", "True Positive"
  ),
  nrow = 2,
  byrow = TRUE
)

# Draw heatmap cells
for (i in 1:2) {
  for (j in 1:2) {
    
    rect(
      j - 1,
      2 - i,
      j,
      3 - i,
      col = bronson_cm_colors[i, j],
      border = "white",
      lwd = 3
    )
    
    text_color <- if (
      i == 1 && j == 1
    ) "white" else "black"
    
    text(
      j - 0.5,
      2.5 - i + 0.25,
      bronson_cm_labels[i, j],
      col = text_color,
      cex = 0.9
    )
    
    text(
      j - 0.5,
      2.5 - i,
      format(
        bronson_confusion_matrix[i, j],
        big.mark = ",",
        scientific = FALSE
      ),
      col = text_color,
      cex = 1.5,
      font = 2
    )
    
    text(
      j - 0.5,
      2.5 - i - 0.25,
      sprintf(
        "%.2f%%",
        bronson_cm_pct[i, j]
      ),
      col = text_color,
      cex = 1
    )
  }
}

# Add classification labels
axis(
  1,
  at = c(0.5, 1.5),
  labels = c("Positive Tip", "Zero Tip"),
  tick = FALSE
)

axis(
  2,
  at = c(0.5, 1.5),
  labels = c("Zero Tip", "Positive Tip"),
  tick = FALSE,
  las = 1
)

# Add axis titles
mtext(
  "Predicted Classification",
  side = 1,
  line = 2.5
)

mtext(
  "Actual Classification",
  side = 2,
  line = 5.5
)

# Add subtitle
mtext(
  paste0(
    "October 2024 Validation | ",
    "Threshold = ",
    sprintf("%.2f", bronson_best_threshold)
  ),
  side = 3,
  line = 0.5,
  cex = 0.9
)

# Add footnote
mtext(
  "N = 2,800,391 | Row-normalized percentages",
  side = 1,
  line = 4.5,
  cex = 0.8
)

# Restore standard plot margins
par(mar = c(5.1, 4.1, 4.1, 2.1))

# STEP 22A: Model Calibration and Brier Score

# Calculate probability performance using DuckDB
bronson_calibration_metrics <- DBI::dbGetQuery(
  bronson_con,
  "
  SELECT
    COUNT(*) AS total_observations,

    AVG(predicted_probability)
      AS mean_predicted_probability,

    AVG(CAST(zero_tip AS DOUBLE))
      AS observed_zero_tip_rate,

    AVG(
      POWER(predicted_probability - zero_tip, 2)
    ) AS brier_score

  FROM bronson_validation_predictions
  "
)

# Calculate baseline Brier score
bronson_baseline_rate <- as.numeric(
  training_check$zero_tips
) / as.numeric(
  training_check$training_records
)

bronson_observed_rate <-
  bronson_calibration_metrics$observed_zero_tip_rate

bronson_calibration_metrics$baseline_brier <-
  bronson_observed_rate *
  (1 - bronson_baseline_rate)^2 +
  (1 - bronson_observed_rate) *
  bronson_baseline_rate^2

# Calculate Brier Skill Score
bronson_calibration_metrics$brier_skill_score <-
  1 - (
    bronson_calibration_metrics$brier_score /
      bronson_calibration_metrics$baseline_brier
  )

# Calculate calibration gap
bronson_calibration_metrics$calibration_gap <-
  bronson_calibration_metrics$mean_predicted_probability -
  bronson_calibration_metrics$observed_zero_tip_rate

# Display calibration results
print(bronson_calibration_metrics)

View(bronson_calibration_metrics)

# Confirm validation population
stopifnot(
  as.numeric(
    bronson_calibration_metrics$total_observations
  ) == 2800391
)

# Confirm valid Brier score
stopifnot(
  bronson_calibration_metrics$brier_score >= 0,
  bronson_calibration_metrics$brier_score <= 1
)

cat("Calibration integrity checks passed.\n")

# STEP 22B: Calibration Reliability Analysis

# Create 10 probability groups using DuckDB

bronson_calibration_bins <- DBI::dbGetQuery(
  bronson_con,
  "
  WITH probability_groups AS (
    SELECT
      zero_tip,
      predicted_probability,

      NTILE(10) OVER (
        ORDER BY predicted_probability
      ) AS probability_group

    FROM bronson_validation_predictions
  )

  SELECT
    probability_group,

    COUNT(*) AS observations,

    MIN(predicted_probability)
      AS min_probability,

    MAX(predicted_probability)
      AS max_probability,

    AVG(predicted_probability)
      AS mean_predicted,

    AVG(CAST(zero_tip AS DOUBLE))
      AS observed_rate

  FROM probability_groups

  GROUP BY probability_group

  ORDER BY probability_group
  "
)

# Calculate calibration gap for each group

bronson_calibration_bins$calibration_gap <-
  bronson_calibration_bins$mean_predicted -
  bronson_calibration_bins$observed_rate

# Calculate Expected Calibration Error

bronson_ece <- weighted.mean(
  abs(bronson_calibration_bins$calibration_gap),
  as.numeric(bronson_calibration_bins$observations)
)

# Display calibration results

print(bronson_calibration_bins)

View(bronson_calibration_bins)

cat(
  "Expected Calibration Error:",
  round(bronson_ece, 6),
  "\n"
)

# Verify all validation observations

stopifnot(
  nrow(bronson_calibration_bins) == 10,
  sum(
    bronson_calibration_bins$observations
  ) == 2800391
)

cat("Calibration group integrity checks passed.\n")

# STEP 22C: Calibration Reliability Curve

# Extract calibration values

cal_predicted <-
  bronson_calibration_bins$mean_predicted * 100

cal_observed <-
  bronson_calibration_bins$observed_rate * 100

# Set common axis limits

cal_limit <- ceiling(
  max(cal_predicted, cal_observed) / 5
) * 5

# Configure plot margins

par(mar = c(5.5, 5, 5, 2))

# Initialize calibration plot

plot(
  cal_predicted,
  cal_observed,
  type = "n",
  xlim = c(0, cal_limit),
  ylim = c(0, cal_limit),
  xaxs = "i",
  yaxs = "i",
  main = "NYC Taxi Zero-Tip Calibration Curve",
  xlab = "Mean Predicted Probability (%)",
  ylab = "Observed Zero-Tip Rate (%)",
  cex.main = 1.2,
  cex.lab = 1.1
)

# Add grid

grid()

# Add perfect calibration reference

abline(
  a = 0,
  b = 1,
  col = "red",
  lty = 2,
  lwd = 2
)

# Add observed model calibration

lines(
  cal_predicted,
  cal_observed,
  type = "b",
  col = "steelblue",
  lwd = 3,
  pch = 19,
  cex = 1.2
)

# Add probability group labels

text(
  cal_predicted,
  cal_observed,
  labels = paste0(
    "D",
    bronson_calibration_bins$probability_group
  ),
  pos = 4,
  cex = 0.75,
  offset = 0.5
)

# Add legend

legend(
  "topleft",
  legend = c(
    "Logistic Regression",
    "Perfect Calibration"
  ),
  col = c("steelblue", "red"),
  lty = c(1, 2),
  lwd = c(3, 2),
  bty = "n",
  cex = 0.85
)

# Add validation subtitle

mtext(
  paste0(
    "October 2024 Validation | ECE = ",
    sprintf("%.4f", bronson_ece * 100),
    " percentage points"
  ),
  side = 3,
  line = 0.5,
  cex = 0.85
)

# Add observation count

mtext(
  "N = 2,800,391 | 10 Probability Deciles",
  side = 1,
  line = 4.5,
  cex = 0.8
)

# Restore standard plot margins

par(mar = c(5.1, 4.1, 4.1, 2.1))

# STEP 23A: Independent Test Dataset

# Confirm trained model and database connection

stopifnot(
  DBI::dbIsValid(bronson_con),
  isTRUE(bronson_logistic_model$converged),
  isTRUE(all.equal(bronson_best_threshold, 0.10))
)

# Create independent November-December test view

DBI::dbExecute(
  bronson_con,
  "
  CREATE OR REPLACE VIEW bronson_test AS

  SELECT *

  FROM bronson_model_features

  WHERE pickup_month IN (11, 12)
  "
)

# Audit independent test population

bronson_test_check <- DBI::dbGetQuery(
  bronson_con,
  "
  SELECT
    COUNT(*) AS test_records,

    SUM(
      CASE WHEN zero_tip = 1
      THEN 1 ELSE 0 END
    ) AS zero_tips,

    SUM(
      CASE WHEN zero_tip = 0
      THEN 1 ELSE 0 END
    ) AS positive_tips,

    ROUND(
      AVG(CAST(zero_tip AS DOUBLE)) * 100,
      4
    ) AS zero_tip_pct

  FROM bronson_test
  "
)

# Display independent test population

print(bronson_test_check)

View(bronson_test_check)

# Verify expected test population

stopifnot(
  as.numeric(
    bronson_test_check$test_records
  ) == 5359780,
  
  as.numeric(
    bronson_test_check$zero_tips
  ) +
    as.numeric(
      bronson_test_check$positive_tips
    ) == 5359780
)

# Verify complete dataset partition

stopifnot(
  21714145 +
    2800391 +
    as.numeric(
      bronson_test_check$test_records
    ) == 29874316
)

cat(
  "Independent test dataset integrity checks passed.\n"
)

cat(
  "Classification threshold:",
  bronson_best_threshold,
  "\n"
)

# ============================================================
# STEP 23B: Generate Independent Test Predictions
# ============================================================

# Verify model and database connection
stopifnot(
  DBI::dbIsValid(bronson_con),
  isTRUE(bronson_logistic_model$converged),
  isTRUE(all.equal(bronson_best_threshold, 0.10))
)

# Extract existing trained model coefficients
bronson_test_coef <- coef(bronson_logistic_model)

# Construct SQL linear predictor
bronson_test_linear <- paste(
  sprintf("%.17g", bronson_test_coef["(Intercept)"]),
  paste(
    sprintf(
      "(%.17g * %s)",
      bronson_test_coef[-1],
      DBI::dbQuoteIdentifier(
        bronson_con,
        names(bronson_test_coef)[-1]
      )
    ),
    collapse = " + "
  ),
  sep = " + "
)

# Generate predictions directly in DuckDB
DBI::dbExecute(
  bronson_con,
  paste0(
    "CREATE OR REPLACE TABLE bronson_test_predictions AS
     SELECT
       zero_tip,
       1.0 / (1.0 + EXP(-eta)) AS predicted_probability
     FROM (
       SELECT
         zero_tip,
         ", bronson_test_linear, " AS eta
       FROM bronson_test
     ) AS scored"
  )
)

# Audit independent test predictions
bronson_test_prediction_audit <- DBI::dbGetQuery(
  bronson_con,
  "
  SELECT
    COUNT(*) AS total_predictions,
    MIN(predicted_probability) AS min_probability,
    MAX(predicted_probability) AS max_probability,
    AVG(predicted_probability) AS mean_probability,
    AVG(CAST(zero_tip AS DOUBLE)) AS actual_zero_tip_rate,
    SUM(
      CASE
        WHEN predicted_probability IS NULL
          OR NOT isfinite(predicted_probability)
          OR predicted_probability < 0
          OR predicted_probability > 1
        THEN 1
        ELSE 0
      END
    ) AS invalid_predictions
  FROM bronson_test_predictions
  "
)

# Display prediction audit
print(bronson_test_prediction_audit)

View(bronson_test_prediction_audit)

# Verify prediction integrity
stopifnot(
  as.numeric(
    bronson_test_prediction_audit$total_predictions
  ) == 5359780,
  as.numeric(
    bronson_test_prediction_audit$invalid_predictions
  ) == 0
)

cat(
  "Independent test prediction integrity checks passed.\n"
)

# ============================================================
# STEP 23C: Independent Test ROC Curve and AUC
# ============================================================

# Generate cumulative ROC statistics in DuckDB

DBI::dbExecute(
  bronson_con,
  "
  CREATE OR REPLACE TABLE bronson_test_roc AS

  WITH grouped AS (
    SELECT
      predicted_probability,
      SUM(CASE WHEN zero_tip = 1 THEN 1 ELSE 0 END) AS positives,
      SUM(CASE WHEN zero_tip = 0 THEN 1 ELSE 0 END) AS negatives
    FROM bronson_test_predictions
    GROUP BY predicted_probability
  ),

  cumulative AS (
    SELECT
      predicted_probability,

      SUM(positives) OVER (
        ORDER BY predicted_probability DESC
        ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
      ) AS tp,

      SUM(negatives) OVER (
        ORDER BY predicted_probability DESC
        ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
      ) AS fp,

      SUM(positives) OVER () AS total_positive,
      SUM(negatives) OVER () AS total_negative

    FROM grouped
  )

  SELECT
    predicted_probability AS threshold,
    CAST(tp AS DOUBLE) / total_positive AS tpr,
    CAST(fp AS DOUBLE) / total_negative AS fpr
  FROM cumulative
  "
)

# Calculate exact test ROC AUC using trapezoidal integration

bronson_test_auc_result <- DBI::dbGetQuery(
  bronson_con,
  "
  WITH intervals AS (
    SELECT
      fpr,
      tpr,
      LAG(fpr, 1, 0.0) OVER (
        ORDER BY threshold DESC
      ) AS previous_fpr,

      LAG(tpr, 1, 0.0) OVER (
        ORDER BY threshold DESC
      ) AS previous_tpr

    FROM bronson_test_roc
  )

  SELECT
    SUM(
      (fpr - previous_fpr) *
      (tpr + previous_tpr) / 2.0
    ) AS auc

  FROM intervals
  "
)

bronson_test_auc <- as.numeric(
  bronson_test_auc_result$auc
)

# Verify AUC integrity

stopifnot(
  is.finite(bronson_test_auc),
  bronson_test_auc >= 0,
  bronson_test_auc <= 1
)

# Compare validation and independent test AUC

bronson_auc_comparison <- data.frame(
  Dataset = c(
    "October Validation",
    "Independent Test"
  ),
  Observations = c(
    2800391,
    5359780
  ),
  ROC_AUC = c(
    bronson_auc,
    bronson_test_auc
  )
)

print(bronson_auc_comparison)

cat(
  "Independent Test ROC AUC:",
  round(bronson_test_auc, 6),
  "\n"
)

cat(
  "AUC Change:",
  round(bronson_test_auc - bronson_auc, 6),
  "\n"
)

View(bronson_auc_comparison)

# ==================================================
# STEP 23D: Comparative ROC Curves
# ==================================================

# Verify database connection
stopifnot(
  DBI::dbIsValid(bronson_con)
)

# Inspect independent test ROC table
bronson_test_roc_columns <- DBI::dbListFields(
  bronson_con,
  "bronson_test_roc"
)

print(bronson_test_roc_columns)

# Retrieve reduced test ROC dataset
bronson_test_roc_display <- DBI::dbGetQuery(
  bronson_con,
  "
  SELECT *
  FROM bronson_test_roc
  USING SAMPLE 10000 ROWS (reservoir)
  "
)

# Standardize column names
names(bronson_test_roc_display) <- tolower(
  names(bronson_test_roc_display)
)

# Prepare validation ROC data
bronson_validation_roc_display <- bronson_roc_display

names(bronson_validation_roc_display) <- tolower(
  names(bronson_validation_roc_display)
)

# Verify required ROC columns
stopifnot(
  all(c("fpr", "tpr") %in%
        names(bronson_test_roc_display)),
  all(c("fpr", "tpr") %in%
        names(bronson_validation_roc_display))
)

# Sort ROC observations
bronson_test_roc_display <-
  bronson_test_roc_display[
    order(
      bronson_test_roc_display$fpr,
      bronson_test_roc_display$tpr
    ), ]

bronson_validation_roc_display <-
  bronson_validation_roc_display[
    order(
      bronson_validation_roc_display$fpr,
      bronson_validation_roc_display$tpr
    ), ]

# Reset graphics settings
graphics.off()

par(
  mar = c(5.5, 5, 4.5, 2),
  xaxs = "i",
  yaxs = "i"
)

# Plot validation ROC curve
plot(
  c(0, bronson_validation_roc_display$fpr, 1),
  c(0, bronson_validation_roc_display$tpr, 1),
  type = "l",
  col = "steelblue",
  lwd = 3,
  xlim = c(0, 1),
  ylim = c(0, 1),
  xlab = "False Positive Rate",
  ylab = "True Positive Rate",
  main = "NYC Taxi Zero-Tip ROC Comparison",
  cex.main = 1.2
)

grid()

# Add independent test ROC curve
lines(
  c(0, bronson_test_roc_display$fpr, 1),
  c(0, bronson_test_roc_display$tpr, 1),
  col = "darkgreen",
  lwd = 3
)

# Add random classifier
abline(
  a = 0,
  b = 1,
  col = "red",
  lty = 2,
  lwd = 2
)

# Add legend
legend(
  "bottomright",
  legend = c(
    paste0(
      "Validation AUC: ",
      sprintf("%.4f", bronson_auc)
    ),
    paste0(
      "Independent Test AUC: ",
      sprintf("%.4f", bronson_test_auc)
    ),
    "Random Classifier: 0.5000"
  ),
  col = c("steelblue", "darkgreen", "red"),
  lty = c(1, 1, 2),
  lwd = c(3, 3, 2),
  bty = "n",
  cex = 0.85
)

# Add subtitle
mtext(
  "October Validation vs. Independent Test",
  side = 3,
  line = 0.5,
  cex = 0.9
)

# Add observation counts
mtext(
  "Validation N = 2,800,391 | Test N = 5,359,780",
  side = 1,
  line = 4,
  cex = 0.8
)

# Display completion message
cat(
  "Comparative ROC visualization completed.\n"
)

# Restore standard margins
par(mar = c(5.1, 4.1, 4.1, 2.1))

# ==================================================
# STEP 23E-A: Independent Test Precision-Recall AUC
# ==================================================

# Verify database connection
stopifnot(
  DBI::dbIsValid(bronson_con)
)

# Independent test population
bronson_test_total_positive <- as.numeric(
  bronson_test_check$zero_tips
)

bronson_test_total_negative <- as.numeric(
  bronson_test_check$positive_tips
)

# Calculate baseline precision
bronson_test_pr_baseline <-
  bronson_test_total_positive /
  (
    bronson_test_total_positive +
      bronson_test_total_negative
  )

# Generate precision-recall table in DuckDB
DBI::dbExecute(
  bronson_con,
  sprintf(
    "
    CREATE OR REPLACE TABLE bronson_test_pr AS

    WITH rates AS (
      SELECT DISTINCT
        CAST(tpr AS DOUBLE) AS recall,
        CAST(fpr AS DOUBLE) AS fpr
      FROM bronson_test_roc
      WHERE tpr IS NOT NULL
        AND fpr IS NOT NULL

      UNION

      SELECT 0.0, 0.0

      UNION

      SELECT 1.0, 1.0
    )

    SELECT
      recall,
      fpr,
      CASE
        WHEN recall = 0 AND fpr = 0 THEN 1.0
        ELSE
          (recall * %f) /
          ((recall * %f) + (fpr * %f))
      END AS precision
    FROM rates
    ",
    bronson_test_total_positive,
    bronson_test_total_positive,
    bronson_test_total_negative
  )
)

# Calculate trapezoidal PR AUC
bronson_test_pr_auc_result <- DBI::dbGetQuery(
  bronson_con,
  "
  WITH ordered_pr AS (
    SELECT
      recall,
      precision,
      LAG(recall) OVER (
        ORDER BY recall, fpr
      ) AS previous_recall,
      LAG(precision) OVER (
        ORDER BY recall, fpr
      ) AS previous_precision
    FROM bronson_test_pr
  )

  SELECT
    SUM(
      (recall - previous_recall) *
      (precision + previous_precision) / 2.0
    ) AS pr_auc
  FROM ordered_pr
  "
)

# Extract independent test PR AUC
bronson_test_pr_auc <- as.numeric(
  bronson_test_pr_auc_result$pr_auc
)

# Calculate PR AUC lift
bronson_test_pr_lift <-
  bronson_test_pr_auc /
  bronson_test_pr_baseline

# Verify calculated results
stopifnot(
  is.finite(bronson_test_pr_auc),
  bronson_test_pr_auc >= 0,
  bronson_test_pr_auc <= 1
)

# Compare validation and independent test
bronson_pr_comparison <- data.frame(
  Dataset = c(
    "October Validation",
    "Independent Test"
  ),
  Observations = c(
    2800391,
    5359780
  ),
  PR_AUC = c(
    bronson_pr_auc,
    bronson_test_pr_auc
  ),
  Baseline_Precision = c(
    bronson_pr_baseline,
    bronson_test_pr_baseline
  ),
  PR_AUC_Lift = c(
    bronson_pr_auc / bronson_pr_baseline,
    bronson_test_pr_lift
  )
)

# Display results
print(bronson_pr_comparison)

cat(
  "Independent Test PR AUC:",
  round(bronson_test_pr_auc, 6),
  "\n"
)

cat(
  "Independent Test Baseline Precision:",
  round(bronson_test_pr_baseline, 6),
  "\n"
)

cat(
  "Independent Test PR AUC Lift:",
  round(bronson_test_pr_lift, 4),
  "\n"
)

cat(
  "Independent test precision-recall analysis completed.\n"
)

View(bronson_pr_comparison)

# ==================================================
# STEP 23E-B: Comparative Precision-Recall Curves
# ==================================================

# Verify required objects
stopifnot(
  DBI::dbIsValid(bronson_con),
  exists("bronson_pr"),
  exists("bronson_test_pr_auc"),
  exists("bronson_pr_auc")
)

# Retrieve reduced independent test PR data
bronson_test_pr_display <- DBI::dbGetQuery(
  bronson_con,
  "
  WITH ranked AS (
    SELECT
      recall,
      precision,
      ROW_NUMBER() OVER (
        ORDER BY recall, fpr
      ) AS rn,
      COUNT(*) OVER () AS total_rows
    FROM bronson_test_pr
  )

  SELECT recall, precision
  FROM ranked
  WHERE rn = 1
     OR rn = total_rows
     OR rn % GREATEST(
       1,
       CAST(FLOOR(total_rows / 10000.0) AS BIGINT)
     ) = 0
  ORDER BY rn
  "
)

# Prepare validation PR data
bronson_validation_pr_display <- bronson_pr[
  unique(
    round(
      seq(
        1,
        nrow(bronson_pr),
        length.out = min(10000, nrow(bronson_pr))
      )
    )
  ),
  c("recall", "precision")
]

# Sort validation data
bronson_validation_pr_display <-
  bronson_validation_pr_display[
    order(bronson_validation_pr_display$recall),
  ]

# Reset graphics device
graphics.off()

# Set plot margins
par(
  mar = c(5.5, 5, 4.5, 2),
  xaxs = "i",
  yaxs = "i"
)

# Create empty plot
plot(
  NA,
  NA,
  xlim = c(0, 1),
  ylim = c(0, 1),
  xlab = "Recall",
  ylab = "Precision",
  main = "NYC Taxi Zero-Tip Precision-Recall Comparison",
  cex.main = 1.1
)

# Add grid
grid()

# Plot validation PR curve
lines(
  bronson_validation_pr_display$recall,
  bronson_validation_pr_display$precision,
  col = "steelblue",
  lwd = 3
)

# Plot independent test PR curve
lines(
  bronson_test_pr_display$recall,
  bronson_test_pr_display$precision,
  col = "darkgreen",
  lwd = 3
)

# Add validation baseline
abline(
  h = bronson_pr_baseline,
  col = "steelblue",
  lty = 2,
  lwd = 2
)

# Add independent test baseline
abline(
  h = bronson_test_pr_baseline,
  col = "darkgreen",
  lty = 2,
  lwd = 2
)

# Add comparison legend
legend(
  x = 0.42,
  y = 0.95,
  legend = c(
    paste0(
      "Validation PR AUC: ",
      sprintf("%.4f", bronson_pr_auc)
    ),
    paste0(
      "Test PR AUC: ",
      sprintf("%.4f", bronson_test_pr_auc)
    ),
    paste0(
      "Validation baseline: ",
      sprintf("%.4f", bronson_pr_baseline)
    ),
    paste0(
      "Test baseline: ",
      sprintf("%.4f", bronson_test_pr_baseline)
    )
  ),
  col = c(
    "steelblue",
    "darkgreen",
    "steelblue",
    "darkgreen"
  ),
  lty = c(1, 1, 2, 2),
  lwd = c(3, 3, 2, 2),
  bty = "n",
  cex = 0.8,
  seg.len = 2
)

# Add subtitle
mtext(
  "October Validation vs. Independent Test",
  side = 3,
  line = 0.5,
  cex = 0.9
)

# Add observation counts
mtext(
  "Validation N = 2,800,391 | Test N = 5,359,780",
  side = 1,
  line = 4,
  cex = 0.8
)

# Display completion message
cat(
  "Comparative precision-recall visualization completed.\n"
)

# Restore standard plot margins
par(mar = c(5.1, 4.1, 4.1, 2.1))

# ==================================================
# STEP 23F-A: Independent Test Confusion Matrix
# ==================================================

# Verify database connection and fixed threshold
stopifnot(
  DBI::dbIsValid(bronson_con),
  isTRUE(all.equal(bronson_best_threshold, 0.10))
)

# Retain validation-selected threshold
bronson_test_threshold <- bronson_best_threshold

# Retrieve independent test classification rates
bronson_test_class_rates <- DBI::dbGetQuery(
  bronson_con,
  sprintf(
    "
    SELECT threshold, tpr, fpr
    FROM bronson_test_roc
    WHERE threshold >= %.17g
    ORDER BY threshold ASC
    LIMIT 1
    ",
    bronson_test_threshold
  )
)

# Verify classification rates
stopifnot(
  nrow(bronson_test_class_rates) == 1,
  all(is.finite(
    bronson_test_class_rates$tpr
  )),
  all(is.finite(
    bronson_test_class_rates$fpr
  ))
)

# Calculate true positives
bronson_test_tp <- round(
  bronson_test_class_rates$tpr *
    bronson_test_total_positive
)

# Calculate false positives
bronson_test_fp <- round(
  bronson_test_class_rates$fpr *
    bronson_test_total_negative
)

# Calculate true negatives
bronson_test_tn <-
  bronson_test_total_negative -
  bronson_test_fp

# Calculate false negatives
bronson_test_fn <-
  bronson_test_total_positive -
  bronson_test_tp

# Generate independent test confusion matrix
bronson_test_confusion_matrix <- matrix(
  c(
    bronson_test_tn,
    bronson_test_fp,
    bronson_test_fn,
    bronson_test_tp
  ),
  nrow = 2,
  byrow = TRUE,
  dimnames = list(
    Actual = c("Positive Tip", "Zero Tip"),
    Predicted = c("Positive Tip", "Zero Tip")
  )
)

# Display confusion matrix
print(bronson_test_confusion_matrix)

# Display row and column totals
print(
  addmargins(bronson_test_confusion_matrix)
)

# Verify independent test population
stopifnot(
  sum(bronson_test_confusion_matrix) == 5359780,
  sum(bronson_test_confusion_matrix[1, ]) ==
    5051867,
  sum(bronson_test_confusion_matrix[2, ]) ==
    307913,
  all(bronson_test_confusion_matrix >= 0)
)

# Display classification threshold
cat(
  "Independent Test Threshold:",
  bronson_test_threshold,
  "\n"
)

# Display completion message
cat(
  "Independent test confusion matrix completed.\n"
)

# Open confusion matrix in data viewer
View(
  as.data.frame.matrix(
    bronson_test_confusion_matrix
  )
)

View(
  as.data.frame.matrix(
    bronson_test_confusion_matrix
  )
)

# ==================================================
# STEP 23F-B: Independent Test Classification Metrics
# ==================================================

TN <- as.numeric(bronson_test_confusion_matrix[1, 1])
FP <- as.numeric(bronson_test_confusion_matrix[1, 2])
FN <- as.numeric(bronson_test_confusion_matrix[2, 1])
TP <- as.numeric(bronson_test_confusion_matrix[2, 2])

bronson_test_n <- TN + FP + FN + TP

bronson_test_accuracy <- (TP + TN) / bronson_test_n

bronson_test_precision <- TP / (TP + FP)

bronson_test_recall <- TP / (TP + FN)

bronson_test_specificity <- TN / (TN + FP)

bronson_test_f1 <- 2 * TP / (2 * TP + FP + FN)

bronson_test_balanced_accuracy <-
  (bronson_test_recall +
     bronson_test_specificity) / 2

bronson_test_baseline_accuracy <-
  (TN + FP) / bronson_test_n

bronson_test_prevalence <-
  (TP + FN) / bronson_test_n

bronson_test_precision_lift <-
  bronson_test_precision / bronson_test_prevalence

bronson_test_classification_metrics <- data.frame(
  Dataset = "Independent Test",
  Observations = bronson_test_n,
  Threshold = bronson_test_threshold,
  Accuracy = bronson_test_accuracy,
  Precision = bronson_test_precision,
  Recall = bronson_test_recall,
  Specificity = bronson_test_specificity,
  F1 = bronson_test_f1,
  Balanced_Accuracy = bronson_test_balanced_accuracy,
  Baseline_Accuracy = bronson_test_baseline_accuracy,
  Precision_Lift = bronson_test_precision_lift
)

print(bronson_test_classification_metrics)

# Verify observation count and classification metrics
stopifnot(
  bronson_test_n == 5359780,
  all(bronson_test_classification_metrics[4:10] >= 0),
  all(bronson_test_classification_metrics[4:10] <= 1)
)

cat(
  "Independent test classification metrics completed.\n"
)

View(bronson_test_classification_metrics)

# ==================================================
# STEP 23F-C: Independent Test Confusion Matrix Plot
# ==================================================

# Retrieve independent test confusion matrix
bronson_test_cm <- bronson_test_confusion_matrix

# Calculate row-normalized percentages
bronson_test_cm_pct <-
  prop.table(bronson_test_cm, margin = 1) * 100

# Define cell colors
bronson_test_cm_colors <- matrix(
  c(
    "#305F83", "#FBE3DF",
    "#FBE3DF", "#ACD7E7"
  ),
  nrow = 2,
  byrow = TRUE
)

# Define classification labels
bronson_test_cm_labels <- matrix(
  c(
    "True Negative", "False Positive",
    "False Negative", "True Positive"
  ),
  nrow = 2,
  byrow = TRUE
)

# Save existing graphical settings
bronson_old_par <- par(no.readonly = TRUE)

# Set plot margins
par(mar = c(6, 7, 5, 2))

# Create empty plotting area
plot(
  NA,
  xlim = c(0, 2),
  ylim = c(0, 2),
  xaxs = "i",
  yaxs = "i",
  axes = FALSE,
  xlab = "",
  ylab = "",
  bty = "n"
)

# Draw confusion matrix cells
for (i in 1:2) {
  
  for (j in 1:2) {
    
    xleft <- j - 1
    ybottom <- 2 - i
    
    rect(
      xleft,
      ybottom,
      xleft + 1,
      ybottom + 1,
      col = bronson_test_cm_colors[i, j],
      border = "white",
      lwd = 3
    )
    
    text_color <- if (
      i == 1 && j == 1
    ) "white" else "black"
    
    # Classification label
    text(
      xleft + 0.5,
      ybottom + 0.75,
      bronson_test_cm_labels[i, j],
      col = text_color,
      cex = 0.9
    )
    
    # Observation count
    text(
      xleft + 0.5,
      ybottom + 0.50,
      format(
        bronson_test_cm[i, j],
        big.mark = ",",
        scientific = FALSE,
        trim = TRUE
      ),
      col = text_color,
      font = 2,
      cex = 1.5
    )
    
    # Row-normalized percentage
    text(
      xleft + 0.5,
      ybottom + 0.25,
      sprintf(
        "%.2f%%",
        bronson_test_cm_pct[i, j]
      ),
      col = text_color,
      cex = 1
    )
  }
}

# Add predicted classification labels
axis(
  1,
  at = c(0.5, 1.5),
  labels = c("Positive Tip", "Zero Tip"),
  tick = FALSE,
  line = 0.5
)

# Add actual classification labels
axis(
  2,
  at = c(0.5, 1.5),
  labels = c("Zero Tip", "Positive Tip"),
  tick = FALSE,
  las = 1,
  line = 0.5
)

# Add main title
title(
  main = "NYC Taxi Zero-Tip Test Confusion Matrix",
  line = 3,
  cex.main = 1.3
)

# Add subtitle
mtext(
  paste0(
    "Independent Test | Threshold = ",
    sprintf("%.2f", bronson_test_threshold)
  ),
  side = 3,
  line = 1.5,
  cex = 0.9
)

# Add axis titles
mtext(
  "Predicted Classification",
  side = 1,
  line = 3,
  cex = 1
)

mtext(
  "Actual Classification",
  side = 2,
  line = 5,
  cex = 1
)

# Add observation count
mtext(
  "N = 5,359,780 | Row-normalized percentages",
  side = 1,
  line = 4.5,
  cex = 0.8
)

# Verify matrix integrity
stopifnot(
  sum(bronson_test_cm) == 5359780,
  all(abs(rowSums(bronson_test_cm_pct) - 100) < 1e-8)
)

# Restore graphical settings
par(bronson_old_par)

# Display completion message
cat(
  "Independent test confusion matrix visualization completed.\n"
)

# ==================================================
# STEP 23G-A: Independent Test Calibration Metrics
# ==================================================

# Verify database connection
stopifnot(DBI::dbIsValid(bronson_con))

# Identify independent test prediction table
bronson_test_tables <- DBI::dbListTables(bronson_con)

bronson_test_candidates <- grep(
  "test.*pred",
  bronson_test_tables,
  value = TRUE,
  ignore.case = TRUE
)

print(bronson_test_candidates)

# Confirm prediction table exists
stopifnot(length(bronson_test_candidates) >= 1)

# Identify required prediction columns
bronson_test_cal_table <- NULL
bronson_test_cal_prob <- NULL

for (tbl in bronson_test_candidates) {
  
  cols <- DBI::dbListFields(bronson_con, tbl)
  
  prob_cols <- intersect(
    c(
      "predicted_probability",
      "pred_probability",
      "probability",
      "pred_prob",
      "predicted_prob",
      "prob_zero_tip",
      "p_zero_tip",
      "pred"
    ),
    cols
  )
  
  if ("zero_tip" %in% cols &&
      length(prob_cols) == 1) {
    
    bronson_test_cal_table <- tbl
    bronson_test_cal_prob <- prob_cols[1]
    
    break
  }
}

# Verify required table and columns
stopifnot(
  !is.null(bronson_test_cal_table),
  !is.null(bronson_test_cal_prob)
)

# Safely quote SQL identifiers
test_tbl <- DBI::dbQuoteIdentifier(
  bronson_con,
  bronson_test_cal_table
)

test_prob <- DBI::dbQuoteIdentifier(
  bronson_con,
  bronson_test_cal_prob
)

# Calculate independent test calibration statistics
bronson_test_calibration_metrics <- DBI::dbGetQuery(
  bronson_con,
  paste0(
    "SELECT
       COUNT(*) AS total_observations,
       AVG(", test_prob, ") AS mean_predicted_probability,
       AVG(CAST(zero_tip AS DOUBLE)) AS observed_zero_tip_rate,
       AVG(POWER(", test_prob, " - zero_tip, 2)) AS brier_score
     FROM ", test_tbl
  )
)

# Calculate baseline Brier score
bronson_test_calibration_metrics$baseline_brier <-
  bronson_test_calibration_metrics$observed_zero_tip_rate *
  (1 -
     bronson_test_calibration_metrics$observed_zero_tip_rate)

# Calculate Brier skill score
bronson_test_calibration_metrics$brier_skill_score <-
  1 -
  bronson_test_calibration_metrics$brier_score /
  bronson_test_calibration_metrics$baseline_brier

# Calculate overall calibration gap
bronson_test_calibration_metrics$calibration_gap <-
  bronson_test_calibration_metrics$mean_predicted_probability -
  bronson_test_calibration_metrics$observed_zero_tip_rate

# Display calibration metrics
print(bronson_test_calibration_metrics)

# Verify independent test calibration integrity
stopifnot(
  as.numeric(
    bronson_test_calibration_metrics$total_observations
  ) == 5359780,
  
  bronson_test_calibration_metrics$brier_score >= 0,
  
  bronson_test_calibration_metrics$brier_score <= 1,
  
  abs(
    bronson_test_calibration_metrics$observed_zero_tip_rate -
      307913 / 5359780
  ) < 1e-8
)

# Display completion message
cat(
  "Independent test calibration integrity checks passed.\n"
)

# Open results in RStudio data viewer
View(bronson_test_calibration_metrics)

# ==================================================
# STEP 23G-B: Independent Test Calibration Deciles
# ==================================================

# Verify database connection
stopifnot(DBI::dbIsValid(bronson_con))

# Generate 10 probability groups in DuckDB
bronson_test_calibration_bins <- DBI::dbGetQuery(
  bronson_con,
  paste0(
    "WITH ranked_predictions AS (
       SELECT
         CAST(zero_tip AS DOUBLE) AS actual,
         ", test_prob, " AS predicted,
         NTILE(10) OVER (
           ORDER BY ", test_prob, "
         ) AS probability_group
       FROM ", test_tbl, "
     )
     SELECT
       probability_group,
       COUNT(*) AS observations,
       MIN(predicted) AS min_probability,
       MAX(predicted) AS max_probability,
       AVG(predicted) AS mean_predicted,
       AVG(actual) AS observed_rate,
       AVG(predicted) - AVG(actual)
         AS calibration_gap
     FROM ranked_predictions
     GROUP BY probability_group
     ORDER BY probability_group"
  )
)

# Display calibration deciles
print(bronson_test_calibration_bins)

# Calculate Expected Calibration Error
bronson_test_ece <- with(
  bronson_test_calibration_bins,
  sum(
    as.numeric(observations) *
      abs(calibration_gap)
  ) / sum(as.numeric(observations))
)

# Display Expected Calibration Error
cat(
  "Independent Test ECE:",
  round(bronson_test_ece, 6),
  "\n"
)

# Display ECE in percentage points
cat(
  "Independent Test ECE (percentage points):",
  round(bronson_test_ece * 100, 4),
  "\n"
)

# Compare validation and independent test ECE
bronson_ece_comparison <- data.frame(
  Dataset = c(
    "October Validation",
    "Independent Test"
  ),
  Observations = c(
    2800391,
    5359780
  ),
  ECE = c(
    bronson_ece,
    bronson_test_ece
  ),
  ECE_Percentage_Points = c(
    bronson_ece * 100,
    bronson_test_ece * 100
  )
)

# Display comparison
print(bronson_ece_comparison)

# Verify calibration group integrity
stopifnot(
  nrow(bronson_test_calibration_bins) == 10,
  
  sum(
    as.numeric(
      bronson_test_calibration_bins$observations
    )
  ) == 5359780,
  
  all(
    as.numeric(
      bronson_test_calibration_bins$observations
    ) == 535978
  ),
  
  bronson_test_ece >= 0,
  
  bronson_test_ece <= 1
)

# Display completion message
cat(
  "Independent test calibration group integrity checks passed.\n"
)

# Open calibration comparison
View(bronson_ece_comparison)

# Open independent test calibration deciles
View(bronson_test_calibration_bins)

# ==================================================
# STEP 23G-C: Independent Test Calibration Curve
# ==================================================

# Verify calibration data
stopifnot(
  nrow(bronson_test_calibration_bins) == 10,
  sum(as.numeric(
    bronson_test_calibration_bins$observations
  )) == 5359780
)

# Convert probabilities to percentages
test_cal_predicted <-
  bronson_test_calibration_bins$mean_predicted * 100

test_cal_observed <-
  bronson_test_calibration_bins$observed_rate * 100

# Establish axis limits
test_cal_limit <- ceiling(
  max(
    test_cal_predicted,
    test_cal_observed
  ) / 5
) * 5

# Save current graphical settings
bronson_old_par <- par(no.readonly = TRUE)

# Configure plot margins
par(
  mar = c(6, 5, 5, 2),
  xaxs = "i",
  yaxs = "i"
)

# Initialize calibration plot
plot(
  test_cal_predicted,
  test_cal_observed,
  type = "n",
  xlim = c(0, test_cal_limit),
  ylim = c(0, test_cal_limit),
  xlab = "Mean Predicted Probability (%)",
  ylab = "Observed Zero-Tip Rate (%)",
  main = "NYC Taxi Zero-Tip Test Calibration Curve",
  cex.main = 1.2,
  cex.lab = 1.1
)

# Add background grid
grid(
  col = "gray85",
  lty = "dotted"
)

# Add perfect calibration reference
abline(
  a = 0,
  b = 1,
  col = "red",
  lty = 2,
  lwd = 2
)

# Add independent test calibration curve
lines(
  test_cal_predicted,
  test_cal_observed,
  col = "darkgreen",
  lwd = 3
)

# Add calibration points
points(
  test_cal_predicted,
  test_cal_observed,
  pch = 19,
  col = "darkgreen",
  cex = 1.3
)

# Add probability decile labels
text(
  test_cal_predicted,
  test_cal_observed,
  labels = paste0("D", 1:10),
  pos = c(3, 1, 3, 1, 3, 1, 3, 1, 3, 4),
  cex = 0.75
)

# Add legend
legend(
  "topleft",
  legend = c(
    "Independent Test",
    "Perfect Calibration"
  ),
  col = c("darkgreen", "red"),
  lty = c(1, 2),
  lwd = c(3, 2),
  seg.len = 2,
  bty = "n",
  cex = 0.85
)

# Add subtitle
mtext(
  paste0(
    "Independent Test | ECE = ",
    sprintf("%.4f", bronson_test_ece * 100),
    " percentage points"
  ),
  side = 3,
  line = 0.5,
  cex = 0.9
)

# Add observation count
mtext(
  "N = 5,359,780 | 10 Probability Deciles",
  side = 1,
  line = 4.5,
  cex = 0.8
)

# Restore graphical settings
par(bronson_old_par)

# Display completion message
cat(
  "Independent test calibration visualization completed.\n"
)

# ==================================================
# STEP 23G-D: Comparative Calibration Visualization
# ==================================================

# Verify calibration datasets
stopifnot(
  nrow(bronson_calibration_bins) == 10,
  nrow(bronson_test_calibration_bins) == 10,
  sum(as.numeric(
    bronson_calibration_bins$observations
  )) == 2800391,
  sum(as.numeric(
    bronson_test_calibration_bins$observations
  )) == 5359780
)

# Convert validation probabilities to percentages
val_cal_x <-
  bronson_calibration_bins$mean_predicted * 100

val_cal_y <-
  bronson_calibration_bins$observed_rate * 100

# Convert independent test probabilities
test_cal_x <-
  bronson_test_calibration_bins$mean_predicted * 100

test_cal_y <-
  bronson_test_calibration_bins$observed_rate * 100

# Establish common axis limits
bronson_comparative_cal_limit <- ceiling(
  max(
    val_cal_x,
    val_cal_y,
    test_cal_x,
    test_cal_y
  ) / 5
) * 5

# Save existing graphical settings
bronson_old_par <- par(no.readonly = TRUE)

# Configure plot margins
par(
  mar = c(6, 5, 5, 2),
  xaxs = "i",
  yaxs = "i"
)

# Initialize comparative calibration plot
plot(
  val_cal_x,
  val_cal_y,
  type = "n",
  xlim = c(0, bronson_comparative_cal_limit),
  ylim = c(0, bronson_comparative_cal_limit),
  xlab = "Mean Predicted Probability (%)",
  ylab = "Observed Zero-Tip Rate (%)",
  main = "NYC Taxi Zero-Tip Calibration Comparison",
  cex.main = 1.15,
  cex.lab = 1.05
)

# Add background grid
grid(
  col = "gray85",
  lty = "dotted"
)

# Add perfect calibration reference
abline(
  a = 0,
  b = 1,
  col = "red",
  lty = 2,
  lwd = 2
)

# Add October validation curve
lines(
  val_cal_x,
  val_cal_y,
  col = "steelblue",
  lwd = 3
)

points(
  val_cal_x,
  val_cal_y,
  col = "steelblue",
  pch = 19,
  cex = 1.1
)

# Add independent test curve
lines(
  test_cal_x,
  test_cal_y,
  col = "darkgreen",
  lwd = 3
)

points(
  test_cal_x,
  test_cal_y,
  col = "darkgreen",
  pch = 17,
  cex = 1.1
)

# Add compact legend
legend(
  "topleft",
  legend = c(
    paste0(
      "Validation ECE: ",
      sprintf("%.4f", bronson_ece * 100),
      " pp"
    ),
    paste0(
      "Test ECE: ",
      sprintf("%.4f", bronson_test_ece * 100),
      " pp"
    ),
    "Perfect Calibration"
  ),
  col = c(
    "steelblue",
    "darkgreen",
    "red"
  ),
  lty = c(1, 1, 2),
  lwd = c(3, 3, 2),
  pch = c(19, 17, NA),
  seg.len = 1.2,
  bty = "n",
  cex = 0.75
)

# Add subtitle
mtext(
  "October Validation vs. Independent Test",
  side = 3,
  line = 0.5,
  cex = 0.9
)

# Add observation counts
mtext(
  "Validation N = 2,800,391 | Test N = 5,359,780",
  side = 1,
  line = 4.5,
  cex = 0.8
)

# Restore graphical settings
par(bronson_old_par)

# Calculate relative ECE improvement
bronson_ece_improvement <- (
  (bronson_ece - bronson_test_ece) /
    bronson_ece
) * 100

# Display ECE improvement
cat(
  "Relative ECE Reduction (%):",
  round(bronson_ece_improvement, 4),
  "\n"
)

# Display completion message
cat(
  "Comparative calibration visualization completed.\n"
)

# ==================================================
# STEP 24A: Final Model Performance Summary
# ==================================================

# Extract validation confusion matrix
val_cm <- as.matrix(bronson_confusion_matrix)

val_tn <- as.numeric(val_cm[1, 1])
val_fp <- as.numeric(val_cm[1, 2])
val_fn <- as.numeric(val_cm[2, 1])
val_tp <- as.numeric(val_cm[2, 2])

# Extract independent test confusion matrix
test_cm <- as.matrix(bronson_test_confusion_matrix)

test_tn <- as.numeric(test_cm[1, 1])
test_fp <- as.numeric(test_cm[1, 2])
test_fn <- as.numeric(test_cm[2, 1])
test_tp <- as.numeric(test_cm[2, 2])

# Verify confusion matrix integrity
stopifnot(
  sum(val_cm) == 2800391,
  sum(test_cm) == 5359780,
  val_tn == 2528733,
  val_tp == 29684,
  test_tn == 4899168,
  test_tp == 54819
)

# Define classification metric function
bronson_calculate_metrics <- function(
    tn, fp, fn, tp
) {
  
  n <- tn + fp + fn + tp
  
  accuracy <- (tp + tn) / n
  precision <- tp / (tp + fp)
  recall <- tp / (tp + fn)
  specificity <- tn / (tn + fp)
  
  f1 <- 2 * precision * recall /
    (precision + recall)
  
  balanced_accuracy <- (
    recall + specificity
  ) / 2
  
  baseline_accuracy <- (tn + fp) / n
  
  zero_tip_rate <- (tp + fn) / n
  
  precision_lift <- precision / zero_tip_rate
  
  c(
    Observations = n,
    Zero_Tip_Rate = zero_tip_rate,
    Accuracy = accuracy,
    Precision = precision,
    Recall = recall,
    Specificity = specificity,
    F1 = f1,
    Balanced_Accuracy = balanced_accuracy,
    Baseline_Accuracy = baseline_accuracy,
    Precision_Lift = precision_lift
  )
}

# Calculate validation classification metrics
bronson_final_val_metrics <-
  bronson_calculate_metrics(
    val_tn,
    val_fp,
    val_fn,
    val_tp
  )

# Calculate independent test classification metrics
bronson_final_test_metrics <-
  bronson_calculate_metrics(
    test_tn,
    test_fp,
    test_fn,
    test_tp
  )

# Combine validation performance metrics
bronson_final_val <- c(
  bronson_final_val_metrics,
  Threshold = bronson_best_threshold,
  ROC_AUC = bronson_auc,
  PR_AUC = bronson_pr_auc,
  PR_AUC_Lift =
    bronson_pr_auc / bronson_pr_baseline,
  Brier_Score =
    bronson_calibration_metrics$brier_score,
  Brier_Skill_Score =
    bronson_calibration_metrics$brier_skill_score,
  ECE = bronson_ece
)

# Combine independent test performance metrics
bronson_final_test <- c(
  bronson_final_test_metrics,
  Threshold = bronson_best_threshold,
  ROC_AUC = bronson_test_auc,
  PR_AUC = bronson_test_pr_auc,
  PR_AUC_Lift = bronson_test_pr_lift,
  Brier_Score =
    bronson_test_calibration_metrics$brier_score,
  Brier_Skill_Score =
    bronson_test_calibration_metrics$brier_skill_score,
  ECE = bronson_test_ece
)

# Create final performance comparison table
bronson_final_performance_summary <- data.frame(
  Metric = names(bronson_final_val),
  October_Validation = as.numeric(
    bronson_final_val
  ),
  Independent_Test = as.numeric(
    bronson_final_test
  ),
  stringsAsFactors = FALSE
)

# Calculate absolute change
bronson_final_performance_summary$Change <-
  bronson_final_performance_summary$Independent_Test -
  bronson_final_performance_summary$October_Validation

# Verify final summary integrity
stopifnot(
  nrow(bronson_final_performance_summary) == 17,
  all(is.finite(
    bronson_final_performance_summary$October_Validation
  )),
  all(is.finite(
    bronson_final_performance_summary$Independent_Test
  )),
  all(is.finite(
    bronson_final_performance_summary$Change
  ))
)

# Display final model performance summary
print(
  bronson_final_performance_summary,
  row.names = FALSE,
  digits = 7
)

# Display completion message
cat(
  "\nFinal model performance summary completed.\n"
)

cat(
  "Total performance metrics:",
  nrow(bronson_final_performance_summary),
  "\n"
)

# Open final summary in RStudio data viewer
View(bronson_final_performance_summary)

# ==================================================
# STEP 24B: Final Model Performance Visualization
# ==================================================

# Select performance metrics for visualization
bronson_plot_metrics <- c(
  "Accuracy",
  "Specificity",
  "ROC_AUC",
  "Balanced_Accuracy",
  "Precision",
  "Recall",
  "F1",
  "PR_AUC"
)

# Extract selected performance metrics
bronson_final_plot_data <-
  bronson_final_performance_summary[
    match(
      bronson_plot_metrics,
      bronson_final_performance_summary$Metric
    ),
  ]

# Assign presentation-friendly labels
bronson_plot_labels <- c(
  "Accuracy",
  "Specificity",
  "ROC AUC",
  "Balanced Accuracy",
  "Precision",
  "Recall",
  "F1 Score",
  "PR AUC"
)

# Create comparison matrix
bronson_performance_matrix <- rbind(
  bronson_final_plot_data$October_Validation,
  bronson_final_plot_data$Independent_Test
) * 100

# Assign matrix labels
rownames(bronson_performance_matrix) <- c(
  "October Validation",
  "Independent Test"
)

colnames(bronson_performance_matrix) <-
  bronson_plot_labels

# Verify visualization data
stopifnot(
  ncol(bronson_performance_matrix) == 8,
  all(is.finite(bronson_performance_matrix)),
  all(bronson_performance_matrix >= 0),
  all(bronson_performance_matrix <= 100)
)

# Preserve existing graphical settings
bronson_old_par <- par(no.readonly = TRUE)

# Configure plot margins
par(
  mfrow = c(1, 1),
  mar = c(5, 7, 4, 2),
  las = 1,
  cex = 0.85
)

# Generate horizontal grouped bar chart
bronson_bar_positions <- barplot(
  bronson_performance_matrix[, 8:1],
  beside = TRUE,
  horiz = TRUE,
  col = c("steelblue", "darkgreen"),
  border = NA,
  xlim = c(0, 115),
  axes = FALSE,
  names.arg = rev(bronson_plot_labels),
  cex.names = 0.85,
  main = "NYC Taxi Zero-Tip Model Performance",
  xlab = "Performance Score (%)",
  cex.main = 1.2
)

# Add horizontal axis
axis(
  side = 1,
  at = seq(0, 100, by = 20),
  labels = paste0(seq(0, 100, by = 20), "%")
)

# Add vertical reference lines
abline(
  v = seq(0, 100, by = 20),
  col = "gray85",
  lty = 3
)

# Add numerical performance labels
text(
  x = as.vector(
    bronson_performance_matrix[, 8:1]
  ),
  y = as.vector(bronson_bar_positions),
  labels = sprintf(
    "%.2f%%",
    as.vector(
      bronson_performance_matrix[, 8:1]
    )
  ),
  pos = 4,
  cex = 0.75
)

# Add comparison legend
legend(
  "bottomright",
  legend = c(
    "October Validation",
    "Independent Test"
  ),
  fill = c("steelblue", "darkgreen"),
  border = NA,
  bty = "n",
  cex = 0.85
)

# Add subtitle
mtext(
  "October Validation vs. Independent Test",
  side = 3,
  line = 0.5,
  cex = 0.9
)

# Add observation counts
mtext(
  paste0(
    "Validation N = 2,800,391 | ",
    "Test N = 5,359,780 | ",
    "Threshold = 0.10"
  ),
  side = 1,
  line = 4.5,
  cex = 0.8
)

# Restore graphical settings
par(bronson_old_par)

# Display completion message
cat(
  "\nFinal model performance visualization completed.\n"
)

cat(
  "Performance metrics visualized:",
  ncol(bronson_performance_matrix),
  "\n"
)

# ==================================================
# STEP 24C: Research Findings and Model Limitations
# ==================================================

# Extract previously calculated performance metrics
bronson_get_metric <- function(metric, dataset) {
  
  index <- match(
    metric,
    bronson_final_performance_summary$Metric
  )
  
  stopifnot(!is.na(index))
  
  as.numeric(
    bronson_final_performance_summary[[dataset]][index]
  )
}

# Calculate relative precision improvement
bronson_precision_improvement <- (
  bronson_get_metric("Precision", "Independent_Test") /
    bronson_get_metric("Precision", "October_Validation") -
    1
) * 100

# Calculate relative PR AUC improvement
bronson_pr_improvement <- (
  bronson_test_pr_auc / bronson_pr_auc - 1
) * 100

# Calculate relative ROC AUC improvement
bronson_roc_improvement <- (
  bronson_test_auc / bronson_auc - 1
) * 100

# Calculate independent test accuracy gap
bronson_accuracy_gap <- (
  bronson_get_metric(
    "Accuracy", "Independent_Test"
  ) -
    bronson_get_metric(
      "Baseline_Accuracy", "Independent_Test"
    )
) * 100

# Calculate percentage of missed zero-tip trips
bronson_missed_zero_tip_pct <- (
  1 - bronson_get_metric(
    "Recall", "Independent_Test"
  )
) * 100

# Calculate total evaluation observations
bronson_total_evaluation <- sum(
  bronson_get_metric(
    "Observations", "October_Validation"
  ),
  bronson_get_metric(
    "Observations", "Independent_Test"
  )
)

# Create final research findings table
bronson_research_findings <- data.frame(
  
  Finding = c(
    "Total Evaluation Observations",
    "Independent Test ROC AUC",
    "Relative ROC AUC Improvement",
    "Independent Test PR AUC",
    "Relative PR AUC Improvement",
    "Relative Precision Improvement",
    "Independent Test Precision Lift",
    "Relative ECE Reduction",
    "Independent Test Brier Skill Score",
    "Accuracy Gap vs Majority Baseline",
    "Missed Zero-Tip Trips",
    "Missed Zero-Tip Percentage"
  ),
  
  Value = c(
    bronson_total_evaluation,
    bronson_test_auc,
    bronson_roc_improvement,
    bronson_test_pr_auc,
    bronson_pr_improvement,
    bronson_precision_improvement,
    bronson_get_metric(
      "Precision_Lift", "Independent_Test"
    ),
    bronson_ece_improvement,
    bronson_test_calibration_metrics$brier_skill_score * 100,
    bronson_accuracy_gap,
    test_fn,
    bronson_missed_zero_tip_pct
  ),
  
  Unit = c(
    "Trips",
    "AUC",
    "%",
    "AUC",
    "%",
    "%",
    "Times Baseline",
    "%",
    "%",
    "Percentage Points",
    "Trips",
    "%"
  ),
  
  stringsAsFactors = FALSE
)

# Round numerical results
bronson_research_findings$Value <- round(
  bronson_research_findings$Value,
  6
)

# Create research limitations table
bronson_research_limitations <- data.frame(
  
  Limitation = c(
    "Class Imbalance",
    "Modest Discriminatory Performance",
    "Low Zero-Tip Recall",
    "Majority-Class Accuracy Baseline",
    "Calibration Differences",
    "Temporal Generalization",
    "Unobserved Explanatory Variables",
    "Recorded Tip Measurement",
    "Predictor Availability"
  ),
  
  Interpretation = c(
    "Zero-tip trips represent a small proportion of observations.",
    "ROC AUC indicates modest classification discrimination.",
    "The model misses most actual zero-tip trips at the selected threshold.",
    "Overall accuracy is below the majority-class baseline.",
    "Predicted probabilities differ from observed rates across probability groups.",
    "Performance may change across future periods and operating conditions.",
    "Passenger behavior and service quality may not be fully captured.",
    "Recorded zero tips may not represent an absence of cash gratuities.",
    "Operational use requires predictors to be available at the intended prediction time."
  ),
  
  stringsAsFactors = FALSE
)

# Verify research findings
stopifnot(
  nrow(bronson_research_findings) == 12,
  nrow(bronson_research_limitations) == 9,
  bronson_total_evaluation == 8160171,
  all(is.finite(bronson_research_findings$Value))
)

# Display research findings
print(
  bronson_research_findings,
  row.names = FALSE
)

# Display research limitations
print(
  bronson_research_limitations,
  row.names = FALSE
)

# Display completion confirmation
cat(
  "\nFinal research findings completed.\n"
)

cat(
  "Research findings:",
  nrow(bronson_research_findings),
  "\n"
)

cat(
  "Research limitations:",
  nrow(bronson_research_limitations),
  "\n"
)

# Open research findings in RStudio
View(bronson_research_findings)

# ==================================================
# STEP 25A: Export Statistical Research Results
# ==================================================

# Create dedicated research output directory
bronson_export_dir <- file.path(
  "C:/Users/brons/Downloads",
  "Bronson_NYC_Taxi_Research_Results"
)

dir.create(
  bronson_export_dir,
  recursive = TRUE,
  showWarnings = FALSE
)

# Create statistical results subdirectory
bronson_stats_dir <- file.path(
  bronson_export_dir,
  "01_Statistical_Results"
)

dir.create(
  bronson_stats_dir,
  recursive = TRUE,
  showWarnings = FALSE
)

# Organize statistical research tables
bronson_export_tables <- list(
  
  "01_Independent_Test_Dataset_Audit" =
    bronson_test_check,
  
  "02_Independent_Test_Prediction_Audit" =
    bronson_test_prediction_audit,
  
  "03_ROC_AUC_Comparison" =
    bronson_auc_comparison,
  
  "04_Precision_Recall_Comparison" =
    bronson_pr_comparison,
  
  "05_Independent_Test_Confusion_Matrix" =
    as.data.frame.matrix(
      bronson_test_confusion_matrix
    ),
  
  "06_Independent_Test_Classification_Metrics" =
    bronson_test_classification_metrics,
  
  "07_Independent_Test_Calibration_Metrics" =
    bronson_test_calibration_metrics,
  
  "08_Independent_Test_Calibration_Deciles" =
    bronson_test_calibration_bins,
  
  "09_Validation_Calibration_Deciles" =
    bronson_calibration_bins,
  
  "10_Calibration_ECE_Comparison" =
    bronson_ece_comparison,
  
  "11_Final_Performance_Summary" =
    bronson_final_performance_summary,
  
  "12_Research_Findings" =
    bronson_research_findings,
  
  "13_Research_Limitations" =
    bronson_research_limitations,
  
  "14_Variance_Inflation_Factors" =
    bronson_vif,
  
  "15_Classification_Threshold_Analysis" =
    bronson_threshold_results
)

# Verify all export objects contain data
stopifnot(
  length(bronson_export_tables) == 15,
  all(
    vapply(
      bronson_export_tables,
      function(x) NROW(x) > 0,
      logical(1)
    )
  )
)

# Export each statistical research table
for (table_name in names(bronson_export_tables)) {
  
  export_file <- file.path(
    bronson_stats_dir,
    paste0(table_name, ".csv")
  )
  
  write.csv(
    bronson_export_tables[[table_name]],
    file = export_file,
    row.names = (
      table_name ==
        "05_Independent_Test_Confusion_Matrix"
    ),
    na = ""
  )
  
  cat(
    "Exported:",
    basename(export_file),
    "\n"
  )
}

# Generate expected file paths
bronson_exported_files <- file.path(
  bronson_stats_dir,
  paste0(
    names(bronson_export_tables),
    ".csv"
  )
)

# Create statistical export manifest
bronson_export_manifest <- data.frame(
  
  File = basename(
    bronson_exported_files
  ),
  
  Records = vapply(
    bronson_export_tables,
    NROW,
    integer(1)
  ),
  
  File_Size_Bytes = file.info(
    bronson_exported_files
  )$size,
  
  Exists = file.exists(
    bronson_exported_files
  ),
  
  stringsAsFactors = FALSE,
  row.names = NULL
)

# Verify exported files
stopifnot(
  nrow(bronson_export_manifest) == 15,
  all(bronson_export_manifest$Exists),
  all(
    bronson_export_manifest$File_Size_Bytes > 0
  )
)

# Verify exported row counts
bronson_csv_rows <- vapply(
  bronson_exported_files,
  function(path) {
    nrow(read.csv(path))
  },
  integer(1)
)

stopifnot(
  all(
    bronson_csv_rows ==
      bronson_export_manifest$Records
  )
)

# Save export manifest
write.csv(
  bronson_export_manifest,
  file.path(
    bronson_stats_dir,
    "00_Statistical_Export_Manifest.csv"
  ),
  row.names = FALSE
)

# Display final export confirmation
cat(
  "\nStatistical research export completed.\n"
)

cat(
  "Statistical tables exported:",
  length(bronson_exported_files),
  "\n"
)

cat(
  "Export integrity checks passed.\n"
)

cat(
  "Output directory:",
  bronson_stats_dir,
  "\n"
)

# Open export manifest in RStudio
View(bronson_export_manifest)

# ==================================================
# STEP 25B: Export High-Resolution Visualizations
# ==================================================

# Create visualization output directory
bronson_plot_dir <- file.path(
  bronson_export_dir,
  "02_Research_Visualizations"
)

dir.create(
  bronson_plot_dir,
  recursive = TRUE,
  showWarnings = FALSE
)

# Define consistent research colors
bronson_val_color <- "#377CA5"
bronson_test_color <- "#006400"
bronson_ref_color <- "#D62728"

# Create reusable high-resolution export function
bronson_save_plot <- function(filename, draw_plot) {
  
  output_file <- file.path(
    bronson_plot_dir,
    filename
  )
  
  png(
    filename = output_file,
    width = 3600,
    height = 2400,
    res = 300,
    bg = "white"
  )
  
  tryCatch(
    {
      par(
        mar = c(6, 6, 5, 3),
        family = "sans"
      )
      
      draw_plot()
    },
    finally = dev.off()
  )
  
  cat("Exported:", filename, "\n")
}

# ==================================================
# Visualization 1: Comparative ROC Curves
# ==================================================

bronson_save_plot(
  "01_ROC_Curve_Comparison.png",
  function() {
    
    plot(
      bronson_validation_roc_display$fpr,
      bronson_validation_roc_display$tpr,
      type = "l",
      col = bronson_val_color,
      lwd = 3,
      xlim = c(0, 1),
      ylim = c(0, 1),
      xlab = "False Positive Rate",
      ylab = "True Positive Rate",
      main = "NYC Taxi Zero-Tip ROC Comparison"
    )
    
    grid()
    
    lines(
      bronson_test_roc_display$fpr,
      bronson_test_roc_display$tpr,
      col = bronson_test_color,
      lwd = 3
    )
    
    abline(
      a = 0,
      b = 1,
      col = bronson_ref_color,
      lty = 2,
      lwd = 2
    )
    
    legend(
      "bottomright",
      legend = c(
        sprintf(
          "Validation AUC: %.4f",
          bronson_auc
        ),
        sprintf(
          "Test AUC: %.4f",
          bronson_test_auc
        ),
        "Random Classifier"
      ),
      col = c(
        bronson_val_color,
        bronson_test_color,
        bronson_ref_color
      ),
      lty = c(1, 1, 2),
      lwd = c(3, 3, 2),
      bty = "n"
    )
    
    mtext(
      "October Validation vs. Independent Test",
      side = 3,
      line = 0.5
    )
    
    mtext(
      "Validation N = 2,800,391 | Test N = 5,359,780",
      side = 1,
      line = 4.5
    )
  }
)

# ==================================================
# Visualization 2: Precision-Recall Comparison
# ==================================================

bronson_save_plot(
  "02_Precision_Recall_Comparison.png",
  function() {
    
    plot(
      bronson_validation_pr_display$recall,
      bronson_validation_pr_display$precision,
      type = "l",
      col = bronson_val_color,
      lwd = 3,
      xlim = c(0, 1),
      ylim = c(0, 1),
      xlab = "Recall",
      ylab = "Precision",
      main = "NYC Taxi Zero-Tip Precision-Recall Comparison"
    )
    
    grid()
    
    lines(
      bronson_test_pr_display$recall,
      bronson_test_pr_display$precision,
      col = bronson_test_color,
      lwd = 3
    )
    
    abline(
      h = bronson_pr_baseline,
      col = bronson_val_color,
      lty = 2,
      lwd = 2
    )
    
    abline(
      h = bronson_test_pr_baseline,
      col = bronson_test_color,
      lty = 2,
      lwd = 2
    )
    
    legend(
      "topright",
      legend = c(
        sprintf(
          "Validation PR AUC: %.4f",
          bronson_pr_auc
        ),
        sprintf(
          "Test PR AUC: %.4f",
          bronson_test_pr_auc
        ),
        sprintf(
          "Validation baseline: %.4f",
          bronson_pr_baseline
        ),
        sprintf(
          "Test baseline: %.4f",
          bronson_test_pr_baseline
        )
      ),
      col = c(
        bronson_val_color,
        bronson_test_color,
        bronson_val_color,
        bronson_test_color
      ),
      lty = c(1, 1, 2, 2),
      lwd = 2,
      bty = "n"
    )
    
    mtext(
      "October Validation vs. Independent Test",
      side = 3,
      line = 0.5
    )
    
    mtext(
      "Validation N = 2,800,391 | Test N = 5,359,780",
      side = 1,
      line = 4.5
    )
  }
)

# ==================================================
# Visualization 3: Comparative Calibration Curves
# ==================================================

bronson_save_plot(
  "03_Calibration_Comparison.png",
  function() {
    
    plot(
      val_cal_x,
      val_cal_y,
      type = "b",
      pch = 19,
      col = bronson_val_color,
      lwd = 3,
      xlim = c(0, 20),
      ylim = c(0, 20),
      xlab = "Mean Predicted Probability (%)",
      ylab = "Observed Zero-Tip Rate (%)",
      main = "NYC Taxi Zero-Tip Calibration Comparison"
    )
    
    grid()
    
    lines(
      test_cal_x,
      test_cal_y,
      type = "b",
      pch = 17,
      col = bronson_test_color,
      lwd = 3
    )
    
    abline(
      a = 0,
      b = 1,
      col = bronson_ref_color,
      lty = 2,
      lwd = 2
    )
    
    legend(
      "topleft",
      legend = c(
        sprintf(
          "Validation ECE: %.4f pp",
          bronson_ece * 100
        ),
        sprintf(
          "Test ECE: %.4f pp",
          bronson_test_ece * 100
        ),
        "Perfect Calibration"
      ),
      col = c(
        bronson_val_color,
        bronson_test_color,
        bronson_ref_color
      ),
      lty = c(1, 1, 2),
      pch = c(19, 17, NA),
      lwd = 2,
      bty = "n"
    )
    
    mtext(
      "October Validation vs. Independent Test",
      side = 3,
      line = 0.5
    )
    
    mtext(
      "Validation N = 2,800,391 | Test N = 5,359,780",
      side = 1,
      line = 4.5
    )
  }
)

# ==================================================
# Visualizations 4 and 5: Confusion Matrices
# ==================================================

bronson_draw_cm <- function(cm, subtitle) {
  
  cm <- as.matrix(cm)
  
  cm_pct <- prop.table(
    cm,
    margin = 1
  ) * 100
  
  par(mar = c(6, 8, 5, 3))
  
  plot.new()
  
  plot.window(
    xlim = c(0, 2),
    ylim = c(0, 2)
  )
  
  cell_colors <- matrix(
    c(
      "#285A78", "#FBE2DD",
      "#FBE2DD", "#ADD8E6"
    ),
    nrow = 2,
    byrow = TRUE
  )
  
  cell_labels <- matrix(
    c(
      "True Negative", "False Positive",
      "False Negative", "True Positive"
    ),
    nrow = 2,
    byrow = TRUE
  )
  
  for (i in 1:2) {
    
    for (j in 1:2) {
      
      x <- j - 1
      y <- 2 - i
      
      rect(
        x, y, x + 1, y + 1,
        col = cell_colors[i, j],
        border = "white",
        lwd = 3
      )
      
      label_color <- if (
        i == 1 && j == 1
      ) "white" else "black"
      
      text(
        x + 0.5,
        y + 0.75,
        cell_labels[i, j],
        col = label_color,
        cex = 1.2
      )
      
      text(
        x + 0.5,
        y + 0.48,
        format(
          cm[i, j],
          big.mark = ",",
          scientific = FALSE,
          trim = TRUE
        ),
        col = label_color,
        font = 2,
        cex = 2
      )
      
      text(
        x + 0.5,
        y + 0.22,
        sprintf("%.2f%%", cm_pct[i, j]),
        col = label_color,
        cex = 1.2
      )
    }
  }
  
  axis(
    1,
    at = c(0.5, 1.5),
    labels = c("Positive Tip", "Zero Tip"),
    tick = FALSE
  )
  
  axis(
    2,
    at = c(1.5, 0.5),
    labels = c("Positive Tip", "Zero Tip"),
    las = 1,
    tick = FALSE
  )
  
  title(
    main = "NYC Taxi Zero-Tip Confusion Matrix",
    xlab = "Predicted Classification"
  )
  
  mtext(
    "Actual Classification",
    side = 2,
    line = 6
  )
  
  mtext(
    subtitle,
    side = 3,
    line = 0.5
  )
  
  mtext(
    paste0(
      "N = ",
      format(
        sum(cm),
        big.mark = ",",
        scientific = FALSE
      ),
      " | Row-normalized percentages"
    ),
    side = 1,
    line = 4.5
  )
}

# Validation confusion matrix
bronson_save_plot(
  "04_Validation_Confusion_Matrix.png",
  function() {
    
    bronson_draw_cm(
      bronson_confusion_matrix,
      "October Validation | Threshold = 0.10"
    )
  }
)

# Independent test confusion matrix
bronson_save_plot(
  "05_Independent_Test_Confusion_Matrix.png",
  function() {
    
    bronson_draw_cm(
      bronson_test_confusion_matrix,
      "Independent Test | Threshold = 0.10"
    )
  }
)

# ==================================================
# Visualization 6: Final Performance Comparison
# ==================================================

bronson_save_plot(
  "06_Final_Model_Performance.png",
  function() {
    
    par(mar = c(6, 11, 5, 4))
    
    selected_metrics <- c(
      "Accuracy",
      "Specificity",
      "ROC_AUC",
      "Balanced_Accuracy",
      "Precision",
      "Recall",
      "F1",
      "PR_AUC"
    )
    
    summary_rows <- match(
      selected_metrics,
      bronson_final_performance_summary$Metric
    )
    
    stopifnot(!anyNA(summary_rows))
    
    performance_data <-
      bronson_final_performance_summary[
        summary_rows,
      ]
    
    performance_matrix <- rbind(
      performance_data$October_Validation,
      performance_data$Independent_Test
    ) * 100
    
    performance_matrix <-
      performance_matrix[, 8:1]
    
    labels <- c(
      "Accuracy",
      "Specificity",
      "ROC AUC",
      "Balanced Accuracy",
      "Precision",
      "Recall",
      "F1 Score",
      "PR AUC"
    )
    
    positions <- barplot(
      performance_matrix,
      beside = TRUE,
      horiz = TRUE,
      names.arg = rev(labels),
      col = c(
        bronson_val_color,
        bronson_test_color
      ),
      border = NA,
      las = 1,
      xlim = c(0, 112),
      axes = FALSE,
      main = "NYC Taxi Zero-Tip Model Performance",
      xlab = "Performance Score (%)"
    )
    
    axis(
      1,
      at = seq(0, 100, 20),
      labels = paste0(
        seq(0, 100, 20),
        "%"
      )
    )
    
    text(
      x = performance_matrix + 1,
      y = positions,
      labels = sprintf(
        "%.2f%%",
        performance_matrix
      ),
      pos = 4,
      cex = 0.85
    )
    
    legend(
      "bottomright",
      legend = c(
        "October Validation",
        "Independent Test"
      ),
      fill = c(
        bronson_val_color,
        bronson_test_color
      ),
      border = NA,
      bty = "n"
    )
    
    mtext(
      "October Validation vs. Independent Test",
      side = 3,
      line = 0.5
    )
    
    mtext(
      "Validation N = 2,800,391 | Test N = 5,359,780",
      side = 1,
      line = 4.5
    )
  }
)

# ==================================================
# Verify All Visualization Exports
# ==================================================

bronson_expected_plots <- c(
  "01_ROC_Curve_Comparison.png",
  "02_Precision_Recall_Comparison.png",
  "03_Calibration_Comparison.png",
  "04_Validation_Confusion_Matrix.png",
  "05_Independent_Test_Confusion_Matrix.png",
  "06_Final_Model_Performance.png"
)

bronson_plot_files <- file.path(
  bronson_plot_dir,
  bronson_expected_plots
)

bronson_plot_manifest <- data.frame(
  
  File = bronson_expected_plots,
  
  Width_Pixels = 3600,
  
  Height_Pixels = 2400,
  
  DPI = 300,
  
  File_Size_Bytes = file.info(
    bronson_plot_files
  )$size,
  
  Exists = file.exists(
    bronson_plot_files
  ),
  
  stringsAsFactors = FALSE
)

# Verify visualization integrity
stopifnot(
  nrow(bronson_plot_manifest) == 6,
  all(bronson_plot_manifest$Exists),
  all(
    bronson_plot_manifest$File_Size_Bytes > 0
  )
)

# Save visualization manifest
write.csv(
  bronson_plot_manifest,
  file.path(
    bronson_plot_dir,
    "00_Visualization_Export_Manifest.csv"
  ),
  row.names = FALSE
)

# Display completion confirmation
cat(
  "\nHigh-resolution visualization export completed.\n"
)

cat(
  "Research visualizations exported:",
  nrow(bronson_plot_manifest),
  "\n"
)

cat(
  "Image resolution: 3600 x 2400 pixels\n"
)

cat(
  "Export resolution: 300 DPI\n"
)

cat(
  "Visualization integrity checks passed.\n"
)

cat(
  "Output directory:",
  bronson_plot_dir,
  "\n"
)

# Open visualization export manifest
View(bronson_plot_manifest)

# ==================================================
# STEP 25C: Save Model and Reproducibility Artifacts
# ==================================================

# Create model and reproducibility directory
bronson_model_dir <- file.path(
  bronson_export_dir,
  "03_Model_and_Reproducibility"
)

dir.create(
  bronson_model_dir,
  recursive = TRUE,
  showWarnings = FALSE
)

# ==================================================
# Verify trained logistic regression model
# ==================================================

stopifnot(
  inherits(bronson_logistic_model, "bigglm"),
  isTRUE(bronson_logistic_model$converged),
  all(is.finite(coef(bronson_logistic_model))),
  isTRUE(all.equal(
    bronson_best_threshold,
    0.10
  ))
)

# ==================================================
# Save trained logistic regression model
# ==================================================

bronson_model_path <- file.path(
  bronson_model_dir,
  "01_Trained_Logistic_Regression_Model.rds"
)

saveRDS(
  bronson_logistic_model,
  file = bronson_model_path,
  compress = TRUE
)

cat("Trained logistic regression model saved.\n")

# ==================================================
# Export regression coefficients
# ==================================================

bronson_saved_coefficients <- data.frame(
  
  Predictor = names(
    coef(bronson_logistic_model)
  ),
  
  Coefficient = as.numeric(
    coef(bronson_logistic_model)
  ),
  
  Odds_Ratio = exp(
    as.numeric(
      coef(bronson_logistic_model)
    )
  ),
  
  stringsAsFactors = FALSE
)

write.csv(
  bronson_saved_coefficients,
  file.path(
    bronson_model_dir,
    "02_Regression_Coefficients.csv"
  ),
  row.names = FALSE
)

# ==================================================
# Save predictor variable definitions
# ==================================================

bronson_saved_predictors <- data.frame(
  
  Predictor_Number = seq_along(
    bronson_predictors
  ),
  
  Predictor = bronson_predictors,
  
  stringsAsFactors = FALSE
)

write.csv(
  bronson_saved_predictors,
  file.path(
    bronson_model_dir,
    "03_Model_Predictors.csv"
  ),
  row.names = FALSE
)

# ==================================================
# Save model formula
# ==================================================

writeLines(
  deparse(
    formula(bronson_logistic_model)
  ),
  con = file.path(
    bronson_model_dir,
    "04_Model_Formula.txt"
  )
)

# ==================================================
# Save classification configuration
# ==================================================

bronson_saved_configuration <- data.frame(
  
  Parameter = c(
    "Model_Type",
    "Target_Variable",
    "Classification_Threshold",
    "Number_of_Predictors",
    "Model_Converged",
    "Random_Seed",
    "Validation_ROC_AUC",
    "Independent_Test_ROC_AUC",
    "Validation_PR_AUC",
    "Independent_Test_PR_AUC",
    "Validation_ECE",
    "Independent_Test_ECE"
  ),
  
  Value = c(
    "Binary Logistic Regression",
    "zero_tip",
    as.character(bronson_best_threshold),
    as.character(length(bronson_predictors)),
    as.character(bronson_logistic_model$converged),
    as.character(SEED),
    as.character(bronson_auc),
    as.character(bronson_test_auc),
    as.character(bronson_pr_auc),
    as.character(bronson_test_pr_auc),
    as.character(bronson_ece),
    as.character(bronson_test_ece)
  ),
  
  stringsAsFactors = FALSE
)

write.csv(
  bronson_saved_configuration,
  file.path(
    bronson_model_dir,
    "05_Model_Configuration.csv"
  ),
  row.names = FALSE
)

# ==================================================
# Save dataset partition information
# ==================================================

bronson_dataset_partitions <- data.frame(
  
  Dataset = c(
    "Training",
    "October Validation",
    "Independent Test"
  ),
  
  Observations = c(
    21714145,
    2800391,
    5359780
  ),
  
  stringsAsFactors = FALSE
)

bronson_dataset_partitions$Percentage <-
  bronson_dataset_partitions$Observations /
  sum(bronson_dataset_partitions$Observations) *
  100

stopifnot(
  sum(
    bronson_dataset_partitions$Observations
  ) == 29874316
)

write.csv(
  bronson_dataset_partitions,
  file.path(
    bronson_model_dir,
    "06_Dataset_Partitions.csv"
  ),
  row.names = FALSE
)

# ==================================================
# Save R computing environment
# ==================================================

writeLines(
  capture.output(sessionInfo()),
  con = file.path(
    bronson_model_dir,
    "07_R_Session_Information.txt"
  )
)

# ==================================================
# Save installed package versions
# ==================================================

bronson_installed_packages <- as.data.frame(
  installed.packages()[
    ,
    c("Package", "Version", "Built"),
    drop = FALSE
  ],
  stringsAsFactors = FALSE
)

write.csv(
  bronson_installed_packages,
  file.path(
    bronson_model_dir,
    "08_Installed_Package_Versions.csv"
  ),
  row.names = FALSE
)

# ==================================================
# Save complete research R script
# ==================================================

bronson_source_script <- rstudioapi::getSourceEditorContext()$path

stopifnot(
  nzchar(bronson_source_script),
  file.exists(bronson_source_script),
  basename(bronson_source_script) ==
    "Bronson_Zero_Tip_Logistic_Regression.R"
)

bronson_script_copied <- file.copy(
  
  from = bronson_source_script,
  
  to = file.path(
    bronson_model_dir,
    "09_Bronson_Zero_Tip_Logistic_Regression.R"
  ),
  
  overwrite = TRUE
)

stopifnot(bronson_script_copied)

cat("Research R script saved.\n")

# ==================================================
# Save research metadata
# ==================================================

bronson_research_metadata <- c(
  
  "Research Project: NYC Taxi Zero-Tip Prediction",
  
  "Researcher: Bronson Pada",
  
  "Model: Binary Logistic Regression",
  
  "Target: Recorded Zero-Tip Classification",
  
  paste(
    "Export Date:",
    Sys.time()
  ),
  
  paste(
    "R Version:",
    R.version.string
  ),
  
  paste(
    "Total Analytical Dataset:",
    format(
      sum(bronson_dataset_partitions$Observations),
      big.mark = ",",
      scientific = FALSE
    )
  ),
  
  "Training Observations: 21,714,145",
  
  "October Validation Observations: 2,800,391",
  
  "Independent Test Observations: 5,359,780",
  
  "Classification Threshold: 0.10",
  
  paste(
    "Independent Test ROC AUC:",
    round(bronson_test_auc, 6)
  ),
  
  paste(
    "Independent Test PR AUC:",
    round(bronson_test_pr_auc, 6)
  ),
  
  paste(
    "Independent Test Precision Lift:",
    round(bronson_test_precision_lift, 6)
  ),
  
  paste(
    "Independent Test PR AUC Lift:",
    round(bronson_test_pr_lift, 6)
  ),
  
  paste(
    "Independent Test ECE:",
    round(bronson_test_ece * 100, 4),
    "percentage points"
  )
)

writeLines(
  bronson_research_metadata,
  con = file.path(
    bronson_model_dir,
    "10_Research_Metadata.txt"
  )
)

# ==================================================
# Verify saved model can be reloaded
# ==================================================

bronson_reloaded_model <- readRDS(
  bronson_model_path
)

stopifnot(
  
  inherits(
    bronson_reloaded_model,
    "bigglm"
  ),
  
  isTRUE(
    bronson_reloaded_model$converged
  ),
  
  isTRUE(
    all.equal(
      coef(bronson_reloaded_model),
      coef(bronson_logistic_model)
    )
  ),
  
  identical(
    formula(bronson_reloaded_model),
    formula(bronson_logistic_model)
  )
)

cat("Saved model reload verification passed.\n")

# Release duplicate model from memory
rm(bronson_reloaded_model)

invisible(gc())

# ==================================================
# Generate reproducibility export manifest
# ==================================================

bronson_expected_model_files <- c(
  "01_Trained_Logistic_Regression_Model.rds",
  "02_Regression_Coefficients.csv",
  "03_Model_Predictors.csv",
  "04_Model_Formula.txt",
  "05_Model_Configuration.csv",
  "06_Dataset_Partitions.csv",
  "07_R_Session_Information.txt",
  "08_Installed_Package_Versions.csv",
  "09_Bronson_Zero_Tip_Logistic_Regression.R",
  "10_Research_Metadata.txt"
)

bronson_model_files <- file.path(
  bronson_model_dir,
  bronson_expected_model_files
)

bronson_model_manifest <- data.frame(
  
  File = bronson_expected_model_files,
  
  File_Size_Bytes = file.info(
    bronson_model_files
  )$size,
  
  Exists = file.exists(
    bronson_model_files
  ),
  
  MD5_Checksum = unname(
    tools::md5sum(bronson_model_files)
  ),
  
  stringsAsFactors = FALSE
)

# ==================================================
# Verify reproducibility artifact integrity
# ==================================================

stopifnot(
  
  nrow(bronson_model_manifest) == 10,
  
  all(bronson_model_manifest$Exists),
  
  all(
    bronson_model_manifest$File_Size_Bytes > 0
  ),
  
  all(
    !is.na(bronson_model_manifest$MD5_Checksum)
  )
)

# Save reproducibility manifest
write.csv(
  bronson_model_manifest,
  file.path(
    bronson_model_dir,
    "00_Model_Reproducibility_Manifest.csv"
  ),
  row.names = FALSE
)

# ==================================================
# Display final completion confirmation
# ==================================================

cat(
  "\nModel and reproducibility export completed.\n"
)

cat(
  "Reproducibility artifacts exported:",
  nrow(bronson_model_manifest),
  "\n"
)

cat(
  "Saved model reload verification passed.\n"
)

cat(
  "Reproducibility integrity checks passed.\n"
)

cat(
  "Output directory:",
  bronson_model_dir,
  "\n"
)

# Open reproducibility manifest in RStudio
View(bronson_model_manifest)

# ============================================================
# STEP 25D: Final Research Integrity Audit
# ============================================================

# Define research output directories

bronson_audit_root <- file.path(
  "C:/Users/brons/Downloads",
  "Bronson_NYC_Taxi_Research_Results"
)

bronson_audit_stats <- file.path(
  bronson_audit_root,
  "01_Statistical_Results"
)

bronson_audit_plots <- file.path(
  bronson_audit_root,
  "02_Research_Visualizations"
)

bronson_audit_model <- file.path(
  bronson_audit_root,
  "03_Model_and_Reproducibility"
)

# Identify exported research artifacts

bronson_audit_csv_files <- file.path(
  bronson_audit_stats,
  bronson_export_manifest$File
)

bronson_audit_png_files <- file.path(
  bronson_audit_plots,
  bronson_plot_manifest$File
)

bronson_audit_model_files <- file.path(
  bronson_audit_model,
  bronson_model_manifest$File
)

# Combine all research artifacts

bronson_all_artifacts <- c(
  bronson_audit_csv_files,
  bronson_audit_png_files,
  bronson_audit_model_files
)

# Verify exported artifact counts

stopifnot(
  length(bronson_audit_csv_files) == 15,
  length(bronson_audit_png_files) == 6,
  length(bronson_audit_model_files) == 10,
  length(bronson_all_artifacts) == 31,
  all(file.exists(bronson_all_artifacts)),
  all(file.info(bronson_all_artifacts)$size > 0)
)

# Verify reproducibility checksums

bronson_current_checksums <- unname(
  tools::md5sum(bronson_audit_model_files)
)

bronson_checksum_verified <- all(
  bronson_current_checksums ==
    as.character(bronson_model_manifest$MD5_Checksum)
)

stopifnot(bronson_checksum_verified)

# Reload trained logistic regression model

bronson_final_saved_model <- readRDS(
  file.path(
    bronson_audit_model,
    "01_Trained_Logistic_Regression_Model.rds"
  )
)

# Verify saved BigGLM model

bronson_model_verified <- (
  inherits(bronson_final_saved_model, "bigglm") &&
    isTRUE(bronson_final_saved_model$converged) &&
    isTRUE(
      all.equal(
        coef(bronson_final_saved_model),
        coef(bronson_logistic_model)
      )
    )
)

stopifnot(bronson_model_verified)

# Verify dataset partitions

bronson_training_records <- 21714145

bronson_validation_records <- 2800391

bronson_testing_records <- as.numeric(
  bronson_test_check$test_records
)

bronson_total_records <- sum(
  bronson_training_records,
  bronson_validation_records,
  bronson_testing_records
)

stopifnot(
  bronson_total_records == 29874316,
  bronson_testing_records == 5359780,
  bronson_validation_records +
    bronson_testing_records == 8160171
)

# Verify independent test predictions

stopifnot(
  as.numeric(
    bronson_test_prediction_audit$total_predictions
  ) == bronson_testing_records,
  as.numeric(
    bronson_test_prediction_audit$invalid_predictions
  ) == 0
)

# Verify classification threshold

stopifnot(
  isTRUE(
    all.equal(bronson_best_threshold, 0.10)
  )
)

# Verify confusion matrix totals

stopifnot(
  sum(bronson_test_confusion_matrix) ==
    bronson_testing_records
)

# Verify final research performance summary

stopifnot(
  nrow(bronson_final_performance_summary) == 17,
  nrow(bronson_research_findings) == 12
)

# Create final research audit table

bronson_final_integrity_audit <- data.frame(
  Audit_Check = c(
    "Statistical CSV artifacts",
    "Research PNG visualizations",
    "Model reproducibility artifacts",
    "Total exported research artifacts",
    "All artifact files exist",
    "All artifact files nonempty",
    "Model artifact MD5 verification",
    "Saved BigGLM model verification",
    "Training observations",
    "Validation observations",
    "Independent test observations",
    "Total partitioned observations",
    "Total evaluation observations",
    "Independent test predictions",
    "Invalid test predictions",
    "Classification threshold",
    "Independent confusion matrix total",
    "Final performance metrics",
    "Research findings"
  ),
  
  Verified_Value = c(
    length(bronson_audit_csv_files),
    length(bronson_audit_png_files),
    length(bronson_audit_model_files),
    length(bronson_all_artifacts),
    all(file.exists(bronson_all_artifacts)),
    all(file.info(bronson_all_artifacts)$size > 0),
    bronson_checksum_verified,
    bronson_model_verified,
    bronson_training_records,
    bronson_validation_records,
    bronson_testing_records,
    bronson_total_records,
    bronson_validation_records +
      bronson_testing_records,
    as.numeric(
      bronson_test_prediction_audit$total_predictions
    ),
    as.numeric(
      bronson_test_prediction_audit$invalid_predictions
    ),
    bronson_best_threshold,
    sum(bronson_test_confusion_matrix),
    nrow(bronson_final_performance_summary),
    nrow(bronson_research_findings)
  ),
  
  Status = rep("PASS", 19)
)

# Create final audit output directory

bronson_final_audit_dir <- file.path(
  bronson_audit_root,
  "04_Final_Research_Audit"
)

dir.create(
  bronson_final_audit_dir,
  recursive = TRUE,
  showWarnings = FALSE
)

# Export final integrity audit

write.csv(
  bronson_final_integrity_audit,
  file.path(
    bronson_final_audit_dir,
    "01_Final_Research_Integrity_Audit.csv"
  ),
  row.names = FALSE
)

# Create master artifact manifest

bronson_master_manifest <- data.frame(
  File = basename(bronson_all_artifacts),
  
  Category = c(
    rep("Statistical Results", 15),
    rep("Research Visualizations", 6),
    rep("Model and Reproducibility", 10)
  ),
  
  File_Size_Bytes = file.info(
    bronson_all_artifacts
  )$size,
  
  Exists = file.exists(
    bronson_all_artifacts
  ),
  
  MD5_Checksum = unname(
    tools::md5sum(bronson_all_artifacts)
  )
)

# Export master artifact manifest

write.csv(
  bronson_master_manifest,
  file.path(
    bronson_final_audit_dir,
    "02_Master_Research_Artifact_Manifest.csv"
  ),
  row.names = FALSE
)

# Verify final audit exports

stopifnot(
  file.exists(
    file.path(
      bronson_final_audit_dir,
      "01_Final_Research_Integrity_Audit.csv"
    )
  ),
  file.exists(
    file.path(
      bronson_final_audit_dir,
      "02_Master_Research_Artifact_Manifest.csv"
    )
  )
)

# Display final audit completion results

cat("\n")
cat("========================================\n")
cat("FINAL RESEARCH INTEGRITY AUDIT PASSED\n")
cat("========================================\n")

cat(
  "Integrity checks passed:",
  nrow(bronson_final_integrity_audit),
  "\n"
)

cat(
  "Research artifacts verified:",
  nrow(bronson_master_manifest),
  "\n"
)

cat(
  "Total partitioned observations:",
  format(bronson_total_records, big.mark = ","),
  "\n"
)

cat(
  "Total evaluation observations:",
  format(
    bronson_validation_records +
      bronson_testing_records,
    big.mark = ","
  ),
  "\n"
)

cat(
  "Output directory:",
  bronson_final_audit_dir,
  "\n"
)

# Open final integrity audit in RStudio

View(bronson_final_integrity_audit)

# ============================================================
# STEP 25E: Final Research Script Synchronization
# ============================================================

# Identify the current research script

bronson_source_script <- rstudioapi::getSourceEditorContext()$path

# Verify source script

stopifnot(
  nzchar(bronson_source_script),
  file.exists(bronson_source_script),
  basename(bronson_source_script) ==
    "Bronson_Zero_Tip_Logistic_Regression.R"
)

# Define exported research script destination

bronson_final_script_path <- file.path(
  bronson_audit_model,
  "09_Bronson_Zero_Tip_Logistic_Regression.R"
)

# Synchronize complete research script

bronson_final_script_copied <- file.copy(
  from = bronson_source_script,
  to = bronson_final_script_path,
  overwrite = TRUE
)

stopifnot(bronson_final_script_copied)

# Calculate source and exported script checksums

bronson_source_md5 <- unname(
  tools::md5sum(bronson_source_script)
)

bronson_exported_md5 <- unname(
  tools::md5sum(bronson_final_script_path)
)

# Verify exact script synchronization

stopifnot(
  identical(
    bronson_source_md5,
    bronson_exported_md5
  )
)

# Refresh model reproducibility manifest

bronson_model_manifest$File_Size_Bytes <-
  file.info(bronson_audit_model_files)$size

bronson_model_manifest$Exists <-
  file.exists(bronson_audit_model_files)

bronson_model_manifest$MD5_Checksum <-
  unname(tools::md5sum(bronson_audit_model_files))
# Save refreshed model reproducibility manifest

write.csv(
  bronson_model_manifest,
  file.path(
    bronson_model_dir,
    "00_Model_Reproducibility_Manifest.csv"
  ),
  row.names = FALSE
)
# Refresh master research artifact manifest

bronson_master_manifest$File_Size_Bytes <-
  file.info(bronson_all_artifacts)$size

bronson_master_manifest$Exists <-
  file.exists(bronson_all_artifacts)

bronson_master_manifest$MD5_Checksum <-
  unname(tools::md5sum(bronson_all_artifacts))

# Export updated master manifest

write.csv(
  bronson_master_manifest,
  file.path(
    bronson_final_audit_dir,
    "02_Master_Research_Artifact_Manifest.csv"
  ),
  row.names = FALSE
)

# Verify updated research artifact integrity

stopifnot(
  nrow(bronson_master_manifest) == 31,
  all(bronson_master_manifest$Exists),
  all(bronson_master_manifest$File_Size_Bytes > 0),
  all(!is.na(bronson_master_manifest$MD5_Checksum)),
  identical(
    bronson_master_manifest$MD5_Checksum,
    unname(tools::md5sum(bronson_all_artifacts))
  )
)

# Create script synchronization audit

bronson_script_sync_audit <- data.frame(
  Audit_Check = c(
    "Source research script exists",
    "Exported research script exists",
    "Script synchronization successful",
    "Source and export MD5 match",
    "Master artifact manifest updated",
    "Research artifacts verified"
  ),
  Verified_Value = c(
    file.exists(bronson_source_script),
    file.exists(bronson_final_script_path),
    bronson_final_script_copied,
    identical(
      bronson_source_md5,
      bronson_exported_md5
    ),
    TRUE,
    nrow(bronson_master_manifest)
  ),
  Status = rep("PASS", 6)
)

# Export synchronization audit

write.csv(
  bronson_script_sync_audit,
  file.path(
    bronson_final_audit_dir,
    "03_Final_Script_Synchronization_Audit.csv"
  ),
  row.names = FALSE
)

# Display completion results

cat("\n")
cat("========================================\n")
cat("FINAL SCRIPT SYNCHRONIZATION PASSED\n")
cat("========================================\n")

cat(
  "Synchronization checks passed:",
  nrow(bronson_script_sync_audit),
  "\n"
)

cat(
  "Final script size:",
  file.info(bronson_final_script_path)$size,
  "bytes\n"
)

cat(
  "Final script MD5:",
  bronson_exported_md5,
  "\n"
)

cat(
  "Research artifacts verified:",
  nrow(bronson_master_manifest),
  "\n"
)

# Open synchronization audit in RStudio

View(bronson_script_sync_audit)

# ============================================================
# STEP 25F: Final Research ZIP Archive and Delivery Package
# ============================================================

# Define research root directory

bronson_research_root <- dirname(
  bronson_stats_dir
)

stopifnot(
  dir.exists(bronson_research_root)
)

# Define final ZIP archive location

bronson_final_zip <- file.path(
  dirname(bronson_research_root),
  "Bronson_NYC_Taxi_Research_Final.zip"
)

# ============================================================
# Synchronize final script including Step 25F
# ============================================================

bronson_source_script <- rstudioapi::getSourceEditorContext()$path

stopifnot(
  nzchar(bronson_source_script),
  file.exists(bronson_source_script),
  basename(bronson_source_script) ==
    "Bronson_Zero_Tip_Logistic_Regression.R"
)

bronson_final_script_path <- file.path(
  bronson_audit_model,
  "09_Bronson_Zero_Tip_Logistic_Regression.R"
)

stopifnot(
  file.copy(
    bronson_source_script,
    bronson_final_script_path,
    overwrite = TRUE
  )
)

# Verify final script checksum

stopifnot(
  identical(
    unname(tools::md5sum(bronson_source_script)),
    unname(tools::md5sum(bronson_final_script_path))
  )
)

# ============================================================
# Refresh final research manifests
# ============================================================

bronson_model_manifest$File_Size_Bytes <-
  file.info(bronson_audit_model_files)$size

bronson_model_manifest$Exists <-
  file.exists(bronson_audit_model_files)

bronson_model_manifest$MD5_Checksum <-
  unname(tools::md5sum(bronson_audit_model_files))
# Save refreshed model reproducibility manifest

write.csv(
  bronson_model_manifest,
  file.path(
    bronson_model_dir,
    "00_Model_Reproducibility_Manifest.csv"
  ),
  row.names = FALSE
)
bronson_master_manifest$File_Size_Bytes <-
  file.info(bronson_all_artifacts)$size

bronson_master_manifest$Exists <-
  file.exists(bronson_all_artifacts)

bronson_master_manifest$MD5_Checksum <-
  unname(tools::md5sum(bronson_all_artifacts))

# Export refreshed master manifest

write.csv(
  bronson_master_manifest,
  file.path(
    bronson_final_audit_dir,
    "02_Master_Research_Artifact_Manifest.csv"
  ),
  row.names = FALSE
)

# Verify all 31 core research artifacts

stopifnot(
  nrow(bronson_master_manifest) == 31,
  all(bronson_master_manifest$Exists),
  all(bronson_master_manifest$File_Size_Bytes > 0),
  identical(
    bronson_master_manifest$MD5_Checksum,
    unname(tools::md5sum(bronson_all_artifacts))
  )
)

# ============================================================
# Identify final research delivery files
# ============================================================

bronson_delivery_files <- list.files(
  bronson_research_root,
  recursive = TRUE,
  full.names = FALSE,
  all.files = FALSE
)

bronson_delivery_paths <- file.path(
  bronson_research_root,
  bronson_delivery_files
)

# Verify delivery files

stopifnot(
  length(bronson_delivery_files) >= 34,
  all(file.exists(bronson_delivery_paths)),
  all(file.info(bronson_delivery_paths)$size > 0)
)

# ============================================================
# Create final ZIP archive
# ============================================================

# Install ZIP package if required

if (!requireNamespace("zip", quietly = TRUE)) {
  install.packages("zip")
}

# Create ZIP archive

zip::zipr(
  zipfile = bronson_final_zip,
  files = bronson_delivery_files,
  root = bronson_research_root,
  include_directories = FALSE,
  mode = "mirror"
)

# Verify ZIP archive exists

stopifnot(
  file.exists(bronson_final_zip),
  file.info(bronson_final_zip)$size > 0
)

# ============================================================
# Verify ZIP archive contents
# ============================================================

bronson_zip_contents <- zip::zip_list(
  bronson_final_zip
)

stopifnot(
  nrow(bronson_zip_contents) ==
    length(bronson_delivery_files),
  setequal(
    bronson_zip_contents$filename,
    bronson_delivery_files
  )
)

# Extract archive temporarily for checksum verification

bronson_zip_verify_dir <- tempfile(
  "bronson_zip_verification_"
)

dir.create(bronson_zip_verify_dir)

zip::unzip(
  bronson_final_zip,
  exdir = bronson_zip_verify_dir
)

bronson_extracted_paths <- file.path(
  bronson_zip_verify_dir,
  bronson_delivery_files
)

# Verify extracted files match original files

bronson_zip_md5_verified <- identical(
  unname(tools::md5sum(bronson_delivery_paths)),
  unname(tools::md5sum(bronson_extracted_paths))
)

stopifnot(bronson_zip_md5_verified)

# Remove temporary verification directory

unlink(
  bronson_zip_verify_dir,
  recursive = TRUE
)

# ============================================================
# Create final delivery manifest
# ============================================================

bronson_delivery_manifest <- data.frame(
  File = bronson_delivery_files,
  File_Size_Bytes = file.info(
    bronson_delivery_paths
  )$size,
  MD5_Checksum = unname(
    tools::md5sum(bronson_delivery_paths)
  ),
  Status = "PASS"
)

# ============================================================
# Create final delivery audit
# ============================================================

bronson_final_delivery_audit <- data.frame(
  Audit_Check = c(
    "Research root directory exists",
    "Final research script synchronized",
    "Core research artifacts verified",
    "ZIP archive created",
    "ZIP archive nonempty",
    "ZIP archive file count verified",
    "ZIP archive filenames verified",
    "Extracted file MD5 checksums verified"
  ),
  Verified_Value = c(
    1,
    1,
    nrow(bronson_master_manifest),
    1,
    1,
    nrow(bronson_zip_contents),
    1,
    bronson_zip_md5_verified
  ),
  Status = rep("PASS", 8)
)

# Calculate ZIP archive size

bronson_zip_size_mb <- file.info(
  bronson_final_zip
)$size / 1024^2

# Calculate final ZIP archive checksum

bronson_final_zip_md5 <- unname(
  tools::md5sum(bronson_final_zip)
)

# ============================================================
# Display final research completion results
# ============================================================

cat("\n")
cat("========================================\n")
cat("NYC TAXI RESEARCH PROJECT COMPLETED\n")
cat("========================================\n")

cat(
  "Training observations:",
  format(21714145, big.mark = ","),
  "\n"
)

cat(
  "Validation observations:",
  format(2800391, big.mark = ","),
  "\n"
)

cat(
  "Independent test observations:",
  format(5359780, big.mark = ","),
  "\n"
)

cat(
  "Total partitioned observations:",
  format(29874316, big.mark = ","),
  "\n"
)

cat(
  "Core research artifacts:",
  nrow(bronson_master_manifest),
  "\n"
)

cat(
  "Total archived files:",
  nrow(bronson_zip_contents),
  "\n"
)

cat(
  "Final delivery audit checks passed:",
  nrow(bronson_final_delivery_audit),
  "\n"
)

cat(
  "ZIP archive size (MB):",
  round(bronson_zip_size_mb, 4),
  "\n"
)

cat(
  "ZIP archive MD5:",
  bronson_final_zip_md5,
  "\n"
)

cat(
  "Final ZIP archive:",
  bronson_final_zip,
  "\n"
)

cat("========================================\n")
cat("ALL FINAL DELIVERY CHECKS PASSED\n")
cat("========================================\n")

# Open final delivery audit in RStudio

View(bronson_final_delivery_audit)


# ============================================================
# STEP 25G: Research Metadata Correction and Verification
# ============================================================

# Verify required model performance variables

stopifnot(
  exists("bronson_test_precision_lift"),
  exists("bronson_test_pr_lift"),
  exists("bronson_research_metadata"),
  exists("bronson_model_dir")
)

# Remove previous lift metadata entries

bronson_research_metadata <- bronson_research_metadata[
  !grepl(
    "^Independent Test (Precision|PR AUC) Lift:",
    bronson_research_metadata
  )
]

# Insert corrected performance metadata

bronson_research_metadata <- append(
  bronson_research_metadata,
  c(
    paste(
      "Independent Test Precision Lift:",
      round(bronson_test_precision_lift, 6)
    ),
    paste(
      "Independent Test PR AUC Lift:",
      round(bronson_test_pr_lift, 6)
    )
  ),
  after = match(
    TRUE,
    grepl(
      "^Independent Test PR AUC:",
      bronson_research_metadata
    )
  )
)

# Define metadata output path

bronson_metadata_path <- file.path(
  bronson_model_dir,
  "10_Research_Metadata.txt"
)

# Export corrected research metadata

writeLines(
  bronson_research_metadata,
  con = bronson_metadata_path
)

# Reload corrected metadata

bronson_metadata_verified <- readLines(
  bronson_metadata_path
)

# Verify corrected precision and PR AUC lift

stopifnot(
  sum(grepl(
    "^Independent Test Precision Lift:",
    bronson_metadata_verified
  )) == 1,
  
  sum(grepl(
    "^Independent Test PR AUC Lift:",
    bronson_metadata_verified
  )) == 1,
  
  paste(
    "Independent Test Precision Lift:",
    round(bronson_test_precision_lift, 6)
  ) %in% bronson_metadata_verified,
  
  paste(
    "Independent Test PR AUC Lift:",
    round(bronson_test_pr_lift, 6)
  ) %in% bronson_metadata_verified
)

# Display corrected metadata audit

bronson_metadata_audit <- data.frame(
  Metric = c(
    "Independent Test Precision Lift",
    "Independent Test PR AUC Lift"
  ),
  Verified_Value = c(
    round(bronson_test_precision_lift, 6),
    round(bronson_test_pr_lift, 6)
  ),
  Status = c("PASS", "PASS")
)

cat("\n========================================\n")
cat("STEP 25G: METADATA CORRECTION PASSED\n")
cat("========================================\n")

cat(
  "Independent Test Precision Lift:",
  round(bronson_test_precision_lift, 6),
  "\n"
)

cat(
  "Independent Test PR AUC Lift:",
  round(bronson_test_pr_lift, 6),
  "\n"
)

View(bronson_metadata_audit)
