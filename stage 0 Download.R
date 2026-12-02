# download_tlc_trip_data.R
# Scrapes the NYC TLC Trip Record Data page and downloads every data file it links to.
#
# Usage:   Rscript download_tlc_trip_data.R
# Needs:   install.packages(c("rvest", "xml2"))

library(rvest)
library(xml2)

# ---- Config -----------------------------------------------------------------
page_url          <- "https://www.nyc.gov/site/tlc/about/tlc-trip-record-data.page"
out_dir           <- "tlc_data"
types             <- "yellow"  # yellow taxi only; add "green", "fhv", "fhvhv" to pull the others
years             <- NULL     # NULL = all years, or e.g. 2019:2026
include_reference <- TRUE     # zone lookup CSV, zone shapefile, data dictionaries (PDFs)
dry_run           <- FALSE    # TRUE = list what would be downloaded, fetch nothing

max_retries       <- 5        # attempts per file, per pass (exponential backoff: 2s, 4s, 8s... max 60s)
retry_passes      <- 3        # extra passes over files that still failed after all attempts
pass_cooldown     <- 30       # seconds x pass number to wait before each extra pass

options(timeout = 3600)       # parquet files can be large; default 60s is too short

# ---- 1. Scrape links --------------------------------------------------------
page  <- read_html(page_url)
hrefs <- html_attr(html_elements(page, "a"), "href")
hrefs <- unique(url_absolute(trimws(hrefs[!is.na(hrefs)]), page_url))

trip_re <- "_tripdata_[0-9]{4}-[0-9]{2}\\.parquet$"
ref_re  <- paste0("(taxi_zone_lookup\\.csv|taxi_zones\\.zip|",
                  "data_dictionary_trip_records_yellow\\.pdf|",
                  "trip_record_user_guide\\.pdf|working_parquet_format\\.pdf)$")

trip_urls <- hrefs[grepl(trip_re, hrefs)]
if (length(trip_urls) == 0) {
  stop("No trip-data links found on ", page_url,
       ". The page layout may have changed (or links are now JavaScript-rendered).")
}

files <- data.frame(
  url   = trip_urls,
  file  = basename(trip_urls),
  stringsAsFactors = FALSE
)
files$type  <- sub("_tripdata_.*$", "", files$file)
files$year  <- as.integer(sub("^.*_tripdata_([0-9]{4})-.*$", "\\1", files$file))
files$month <- as.integer(sub("^.*_tripdata_[0-9]{4}-([0-9]{2})\\..*$", "\\1", files$file))

files <- files[files$type %in% types, ]
if (!is.null(years)) files <- files[files$year %in% years, ]
files$dest <- file.path(out_dir, files$type, files$file)

if (include_reference) {
  ref_urls <- hrefs[grepl(ref_re, hrefs)]
  if (length(ref_urls) > 0) {
    ref <- data.frame(url = ref_urls, file = basename(ref_urls),
                      type = "reference", year = NA_integer_, month = NA_integer_,
                      dest = file.path(out_dir, "reference", basename(ref_urls)),
                      stringsAsFactors = FALSE)
    files <- rbind(files, ref)
  }
}

files <- files[order(files$type, files$year, files$month), ]
message(sprintf("Found %d files to fetch (%d trip files).",
                nrow(files), sum(files$type != "reference")))
print(table(files$type))

dir.create(out_dir, showWarnings = FALSE, recursive = TRUE)

# Pre-flight: make sure we can write here, and show free space (curl exit 23 = can't write).
probe <- file.path(out_dir, ".write_test")
if (!isTRUE(suppressWarnings(file.create(probe)))) {
  stop("Can't write to ", normalizePath(out_dir, mustWork = FALSE),
       ". Check folder permissions or pick another out_dir.")
}
file.remove(probe)
if (.Platform$OS.type == "unix") {
  free_gb <- tryCatch({
    df <- suppressWarnings(system2("df", c("-Pk", shQuote(out_dir)), stdout = TRUE, stderr = FALSE))
    as.numeric(strsplit(df[2], "[[:space:]]+")[[1]][4]) / 1024^2
  }, error = function(e) NA_real_, warning = function(w) NA_real_)
  if (!is.na(free_gb)) message(sprintf("Free disk space at %s: %.1f GB", out_dir, free_gb))
}
write.csv(files, file.path(out_dir, "manifest.csv"), row.names = FALSE)
if (dry_run) {
  message("dry_run = TRUE: manifest written to ", file.path(out_dir, "manifest.csv"))
  quit(save = "no", status = 0)
}

# ---- 2. Download helpers ----------------------------------------------------
# A file counts as good if it is non-empty and, for parquet, starts and ends with
# the "PAR1" magic bytes (a truncated download fails this).
is_valid <- function(path) {
  if (!file.exists(path)) return(FALSE)
  n <- file.size(path)
  if (is.na(n) || n == 0) return(FALSE)
  if (!grepl("\\.parquet(\\.part)?$", path)) return(TRUE)
  if (n < 12) return(FALSE)
  magic <- charToRaw("PAR1")
  con <- file(path, "rb")
  on.exit(close(con))
  head <- readBin(con, "raw", 4)
  seek(con, n - 4)
  tail <- readBin(con, "raw", 4)
  identical(head, magic) && identical(tail, magic)
}

# The curl binary lets an interrupted download pick up from the bytes already on disk.
have_curl <- nzchar(Sys.which("curl"))
if (!have_curl) message("curl binary not found: partial files will restart from zero instead of resuming.")

# One download attempt into `part`. Returns NA on success, otherwise an error string.
fetch <- function(url, part, use_curl = have_curl) {
  if (use_curl) {
    out <- suppressWarnings(system2(
      "curl",
      c("-L", "--fail", "--silent", "--show-error", "-C", "-", "-o", shQuote(part), shQuote(url)),
      stdout = TRUE, stderr = TRUE))
    status <- attr(out, "status")
    if (!is.null(status) && status != 0) {
      return(paste0("curl exit ", status, ": ", paste(out, collapse = " ")))
    }
  } else {
    if (file.exists(part)) file.remove(part)
    res <- tryCatch({
      download.file(url, part, mode = "wb", quiet = TRUE, method = "libcurl")
      NA_character_
    }, error   = function(e) conditionMessage(e),
    warning = function(w) conditionMessage(w))
    if (!is.na(res)) return(res)
  }
  if (is_valid(part)) NA_character_ else "download empty or truncated (bad file footer)"
}

# Returns list(status, error). status: "skipped", "downloaded" or "failed".
# Partial bytes stay in <dest>.part between attempts and between runs so they can resume.
download_one <- function(url, dest) {
  if (is_valid(dest)) return(list(status = "skipped", error = NA_character_))
  if (file.exists(dest)) file.remove(dest)   # corrupt/truncated leftover from an earlier run
  dir.create(dirname(dest), showWarnings = FALSE, recursive = TRUE)
  part <- paste0(dest, ".part")
  if (is_valid(part)) {                      # finished downloading but was interrupted before the rename
    file.rename(part, dest)
    return(list(status = "downloaded", error = NA_character_))
  }
  err <- NA_character_
  use_curl <- have_curl
  for (attempt in seq_len(max_retries)) {
    err <- fetch(url, part, use_curl)
    if (is.na(err)) {
      file.rename(part, dest)
      return(list(status = "downloaded", error = NA_character_))
    }
    # keep partial bytes for resuming, unless they are clearly bad
    if (grepl("416|bad file footer", err) && file.exists(part)) file.remove(part)
    if (grepl("curl exit 23", err)) {        # curl couldn't write: retry from scratch without curl's resume
      message("  curl could not write ", part, " (disk full or no permission?); retrying with R's downloader")
      if (file.exists(part)) file.remove(part)
      use_curl <- FALSE
    }
    if (grepl("404", err)) break             # file doesn't exist on the server; retrying won't help
    if (attempt < max_retries) Sys.sleep(min(60, 2^attempt) + runif(1, 0, 1))
  }
  list(status = "failed", error = err)
}

files$status <- NA_character_
files$error  <- NA_character_

# Scan what is already on disk. Complete, valid files are skipped; the disk is the
# source of truth, so an interrupted run can simply be started again.
have     <- vapply(files$dest, is_valid, logical(1))
partials <- !have & file.exists(paste0(files$dest, ".part"))
files$status[have] <- "skipped"
message(sprintf("Scan: %d already on disk (skipping), %d to download (%d of those will resume from a partial file).",
                sum(have), sum(!have), sum(partials)))

run_pass <- function(idx) {
  for (k in seq_along(idx)) {
    i <- idx[k]
    res <- download_one(files$url[i], files$dest[i])
    files$status[i] <<- res$status
    files$error[i]  <<- res$error
    message(sprintf("[%d/%d] %-10s %s%s", k, length(idx), res$status, files$file[i],
                    if (is.na(res$error)) "" else paste0("  (", res$error, ")")))
    if (k %% 25 == 0) write.csv(files, file.path(out_dir, "manifest.csv"), row.names = FALSE)  # checkpoint
  }
}

# ---- 3. Download, then re-try whatever failed -------------------------------
t_start <- Sys.time()
run_pass(which(is.na(files$status)))

for (p in seq_len(retry_passes)) {
  failed_idx <- which(files$status == "failed")
  if (length(failed_idx) == 0) break
  wait <- pass_cooldown * p
  message(sprintf("\nRetry pass %d/%d: %d file(s) still failing, waiting %ds first...",
                  p, retry_passes, length(failed_idx), wait))
  Sys.sleep(wait)
  run_pass(failed_idx)
}

# ---- 4. Report --------------------------------------------------------------
# Writes: manifest.csv (every file + status), download_report.txt (this summary),
#         failed_downloads.csv (only if something failed)
files$size_mb <- ifelse(file.exists(files$dest), file.size(files$dest) / 1024^2, NA_real_)
write.csv(files, file.path(out_dir, "manifest.csv"), row.names = FALSE)

by_type <- do.call(rbind, lapply(split(files, files$type), function(d) {
  data.frame(type        = d$type[1],
             files       = nrow(d),
             downloaded  = sum(d$status == "downloaded"),
             already_had = sum(d$status == "skipped"),
             failed      = sum(d$status == "failed"),
             size_gb     = round(sum(d$size_mb, na.rm = TRUE) / 1024, 2))
}))
rownames(by_type) <- NULL
by_type <- rbind(by_type, data.frame(type = "TOTAL", t(colSums(by_type[, -1]))))

ok           <- files$status %in% c("downloaded", "skipped")
still_failed <- files[files$status == "failed", ]
elapsed_min  <- as.numeric(difftime(Sys.time(), t_start, units = "mins"))

report <- c(
  "=== TLC download report ===",
  sprintf("Finished: %s (download phase took %.1f min)",
          format(Sys.time(), "%Y-%m-%d %H:%M"), elapsed_min),
  sprintf("Good files: %d of %d (%.1f%%): %d downloaded now, %d already on disk",
          sum(ok), nrow(files), 100 * mean(ok),
          sum(files$status == "downloaded"), sum(files$status == "skipped")),
  sprintf("Failed: %d", nrow(still_failed)),
  "",
  capture.output(print(by_type, row.names = FALSE)),
  ""
)

if (nrow(still_failed) > 0) {
  report <- c(report,
              "Failed files (re-run the script later to try again):",
              sprintf("  %s  <- %s", still_failed$file, still_failed$error))
  write.csv(still_failed[, c("type", "year", "month", "file", "url", "error")],
            file.path(out_dir, "failed_downloads.csv"), row.names = FALSE)
} else {
  report <- c(report, "All files downloaded successfully.")
}

writeLines(report, file.path(out_dir, "download_report.txt"))
cat("\n", paste(report, collapse = "\n"), "\n", sep = "")