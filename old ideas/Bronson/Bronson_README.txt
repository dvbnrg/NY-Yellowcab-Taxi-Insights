DS6306 FINAL RESEARCH PROJECT
NYC Taxi Zero-Tip Logistic Regression
Author: Bronson Pada

1. RESEARCH OBJECTIVE
Predict the probability of a recorded zero-dollar card tip.

2. SOFTWARE ENVIRONMENT
R version 4.5.2 (2025-10-31 ucrt)
Development environment: RStudio
Database engine: DuckDB

3. RESEARCH DATASET
Source: 2024 NYC TLC Yellow Taxi Trip Records
Total analytical observations: 29,874,316
Training observations: 21,714,145
Validation observations: 2,800,391
Independent test observations: 5,359,780

4. SOURCE CODE
Bronson_Zero_Tip_Logistic_Regression.R
Total lines: 6341
Syntax verification: PASS

5. PACKAGE REFERENCES
library(DBI)
library(duckdb)
library(ggplot2)
if (!requireNamespace("biglm", quietly = TRUE)) {
library(biglm)
if (!requireNamespace("zip", quietly = TRUE)) {
Additional dependencies: DBI and duckdb
See archived installed package versions.

6. DIRECTORY CONFIGURATION
Original data directory:
C:/Users/brons/Downloads
Local directory references: lines 11, 4016, 5374.
Adapt these paths in a separate working copy.
Preserve the original verified research script.

7. DATABASE
Bronson_Taxi_2024.duckdb

8. MODEL PERFORMANCE
Independent test ROC AUC: 0.624543
Independent test accuracy: 92.43%
Independent test precision: 26.42%
Independent test recall: 17.80%
Precision lift: 4.598268
PR AUC lift: 2.541797
Classification threshold: 0.10

9. RESEARCH LIMITATIONS
Class imbalance and modest discrimination.
Low recall and below-baseline overall accuracy.
Recorded zero card tips may exclude cash tips.
Predictive associations do not establish causation.

10. REPRODUCIBILITY
Review the archived model configuration,
dataset partitions, package versions and manifests.
Full execution requires the appropriate source data.
Cross-computer execution has not been independently tested.

11. FINAL RESEARCH ARCHIVE
Bronson_NYC_Taxi_Research_Final.zip
Archive MD5: b18b41ab42b4b51e348833f30b8995d6

END OF README
