# DS 6306 Final Project | 2024 NYC Yellow Taxi Tips
# Standalone R script. Open in RStudio, set the working directory to the
# project folder containing the monthly Parquet files, then click Source.
# No Knit, Pandoc or LaTeX is needed.
# Final exploratory data analysis: broad tipping insights and focused prediction scope.
# The separate final regression script estimates and evaluates the fixed OLS model.
DATA_DIR <- "."
OUTPUT_DIR <- "output_DS6306_EDA_Final"
CACHE_DIR <- "output_DS6306_EDA/rds"  # Shared with the final regression script.
SEARCH_DIR <- "output_DS6306_Target_Search"
FARE_LIMIT <- 20  # Fixed after exploratory population comparison.
REUSE_SAMPLE <- TRUE  # FALSE forces re-import of the raw files.
packages <- c("arrow", "dplyr", "lubridate", "ggplot2", "openxlsx")
for (pkg in packages) {
  if (!requireNamespace(pkg, quietly=TRUE)) install.packages(pkg, repos="https://cloud.r-project.org")
  if (!requireNamespace(pkg, quietly=TRUE)) stop("Missing package: ", pkg)
}

# ====================================================================
# setup, include=FALSE
# ====================================================================
library(arrow)
library(dplyr)
library(lubridate)
library(ggplot2)
options(stringsAsFactors=FALSE, timeout=600, scipen=999)
SAMPLE_PER_MONTH <- 25000L
MIN_LEVEL <- 100L
SEED <- 6306L
set.seed(SEED)
dir.create(OUTPUT_DIR, recursive=TRUE, showWarnings=FALSE)
navy <- "#002060"; blue <- "#0756B5"; lightblue <- "#83ADD5"
theme_set(theme_minimal(base_size=12) + theme(plot.title=element_text(face="bold", colour=navy), legend.position="bottom", plot.caption=element_text(hjust=0)))
show_table <- function(x, digits=3) { print(as.data.frame(x), digits=digits, row.names=FALSE); invisible(x) }
cache <- CACHE_DIR
dir.create(cache,recursive=TRUE,showWarnings=FALSE)
plot_dir <- file.path(OUTPUT_DIR,"plots")
dir.create(plot_dir,showWarnings=FALSE)
progress <- function(...) {
  msg <- paste0(format(Sys.time(), "%Y-%m-%d %H:%M:%S"), " | ", paste0(..., collapse=""))
  message(msg); cat(msg,"\n",file=file.path(OUTPUT_DIR,"progress.log"),append=TRUE)
}

# ====================================================================
# import-clean
# ====================================================================
progress("import-clean")
original <- c("VendorID","tpep_pickup_datetime","tpep_dropoff_datetime","passenger_count","trip_distance","RatecodeID","store_and_fwd_flag","PULocationID","DOLocationID","payment_type","fare_amount","extra","mta_tax","tip_amount","tolls_amount","improvement_surcharge","total_amount","congestion_surcharge","Airport_fee")
required <- c("VendorID","tpep_pickup_datetime","tpep_dropoff_datetime","passenger_count","trip_distance","PULocationID","DOLocationID","fare_amount","tip_amount","total_amount","tolls_amount")
clock_time <- function(x) as.POSIXct(format(x,tz="UTC",format="%Y-%m-%d %H:%M:%OS6"),tz="UTC",format="%Y-%m-%d %H:%M:%OS")
# Frozen empirical vendor-specific formulas; tip and total are not predictors.
pre_tip <- function(x) {
  common <- with(x, fare_amount+extra+mta_tax+tolls_amount+improvement_surcharge)
  ifelse(x$VendorID==1,common,ifelse(x$VendorID==2,common+x$congestion_surcharge+x$Airport_fee,NA_real_))
}
record_key <- function(x) {
  z <- as.data.frame(x[,original,drop=FALSE])
  for(v in original) {
    z[[v]] <- if(v %in% c("tpep_pickup_datetime","tpep_dropoff_datetime")) as.numeric(clock_time(z[[v]])) else if(v=="store_and_fwd_flag") as.character(z[[v]]) else as.numeric(as.character(z[[v]]))
  }
  z
}
# Reuse a complete cache only; never silently accept an incomplete cache.
cache_names <- c("train","valid","sealed_test","zones","eda_audit")
cache_files <- file.path(cache,paste0(cache_names,".rds"))
if (REUSE_SAMPLE && all(file.exists(cache_files))) {
  progress("Reusing EDA sample and cleansing audit")
  train <- readRDS(cache_files[1]); zones <- readRDS(cache_files[4])
  audit_saved <- readRDS(cache_files[5])
  stopifnot(is.data.frame(train), all(train$.split=="Train"), !anyDuplicated(train$.id),
            all(c(original,"sampling_weight","pickup_month","pre_tip_amount") %in% names(train)))
  list2env(audit_saved,envir=environment())
} else {
  if (any(file.exists(cache_files))) stop("Existing cache is incomplete or reuse is disabled. Preserve it; use a new CACHE_DIR for a fresh import.")
  if (file.exists(file.path(cache,"TEST_OPENED.txt"))) stop("Cache Test already opened; do not replace this sample.")
  progress("Reading and cleaning 12 monthly Parquet files")
  paths <- file.path(DATA_DIR,sprintf("yellow_tripdata_2024-%02d.parquet",1:12))
  if(any(!file.exists(paths))) stop("Missing input files: ",paste(paths[!file.exists(paths)],collapse=", "))
  zone_path <- file.path(DATA_DIR,"taxi_zone_lookup.csv")
  if(!file.exists(zone_path)) download.file("https://d37ci6vzurychx.cloudfront.net/misc/taxi_zone_lookup.csv",zone_path,mode="wb")
  zones <- read.csv(zone_path)
  stopifnot(all(c("LocationID","Borough","Zone") %in% names(zones)),!anyDuplicated(zones$LocationID),all(1:263 %in% zones$LocationID))
  prepare_month <- function(m) {
    x <- as.data.frame(arrow::read_parquet(paths[m],col_select=all_of(original)))
    raw_n <- nrow(x)
    audit <- list(data.frame(Month=m,Step=0L,Rule="Raw records",Removed=0L,Remaining=raw_n))
    retain <- function(x,keep,step,rule) {
      before <- nrow(x); x <- x[which(keep %in% TRUE),,drop=FALSE]
      audit[[length(audit)+1L]] <<- data.frame(Month=m,Step=step,Rule=rule,Removed=before-nrow(x),Remaining=nrow(x))
      x
    }
    p <- clock_time(x$tpep_pickup_datetime)
    good <- function(t) (year(t)==2024 & month(t)==m) %in% TRUE
    current <- good(p); kst <- good(with_tz(p,"Asia/Seoul"))
    timestamp <- data.frame(Month=m,Raw_N=raw_n,Current_Removed=sum(!current),Korea_Removed=sum(!kst))
    missing <- data.frame(Month=m,Variable=original,Missing=vapply(x[original],function(v) sum(is.na(v)),numeric(1)),Raw_N=raw_n)
    x <- retain(x,year(p)==2024 & month(p)==m,1L,"Pickup year and month match source file")
    x <- retain(x,x$payment_type==1,2L,"Credit-card payments only")
    x <- retain(x,x$RatecodeID==1,3L,"Standard metered rate only")
    x <- retain(x,complete.cases(x[,required]),4L,"Required fields are complete")
    x <- retain(x,with(x,is.finite(tip_amount)&tip_amount>=0&is.finite(fare_amount)&fare_amount>0&is.finite(total_amount)&total_amount>0),5L,"Nonnegative tip and positive finite fare and total")
    x <- retain(x,is.finite(x$trip_distance)&x$trip_distance>0,6L,"Positive finite distance")
    x$trip_duration <- as.numeric(difftime(clock_time(x$tpep_dropoff_datetime),clock_time(x$tpep_pickup_datetime),units="mins"))
    x <- retain(x,is.finite(x$trip_duration)&x$trip_duration>0,7L,"Positive finite duration")
    x <- retain(x,x$passenger_count %in% 1:6,8L,"Passenger count between 1 and 6")
    x <- retain(x,x$PULocationID %in% 1:263 & x$DOLocationID %in% 1:263,9L,"Known taxi zone IDs 1-263")
    if(any(!x$VendorID %in% c(1,2))) stop("Unvalidated VendorID in month ",m)
    x$pre_tip_amount <- pre_tip(x)
    x <- retain(x,is.finite(x$pre_tip_amount)&x$pre_tip_amount>0,10L,"Positive reconstructed pre-tip fare")
    x$average_speed <- 60*x$trip_distance/x$trip_duration
    x$fare_per_mile <- x$fare_amount/x$trip_distance
    x$fare_per_minute <- x$fare_amount/x$trip_duration
    x$fare_reconciliation_error <- abs(x$total_amount-x$tip_amount-x$pre_tip_amount)
    p <- clock_time(x$tpep_pickup_datetime); q <- clock_time(x$tpep_dropoff_datetime)
    x$dst_flag <- FALSE
    for(day in c("2024-03-10","2024-11-03")) {
      start <- as.POSIXct(paste(day,"01:00:00"),tz="UTC")
      x$dst_flag <- x$dst_flag | (p < start+3*3600 & q>=start)
    }
    rec <- x %>% group_by(VendorID) %>% summarise(N=n(),Match_Pct=100*mean(fare_reconciliation_error<=.05+1e-8),Mean_Absolute_Difference=mean(fare_reconciliation_error),.groups="drop") %>% mutate(Month=m)
    x <- retain(x,is.finite(x$average_speed)&(x$average_speed<=100|x$dst_flag),11L,"Speed <=100 mph, except DST review records")
    x <- retain(x,!duplicated(record_key(x)),12L,"Retain one copy of each exact source record")
    N <- nrow(x); n <- min(N,SAMPLE_PER_MONTH)
    if(n<100) stop("Insufficient eligible records")
    x <- x[sample.int(N,n),,drop=FALSE]
    x$pickup_month <- m; x$sampling_weight <- N/n
    nt <- floor(.60*n); nv <- floor(.80*n)-nt
    x$.split <- sample(rep(c("Train","Validation","Test"),c(nt,nv,n-nt-nv)))
    x$.id <- sprintf("%02d_%07d",m,seq_len(n))
    list(data=x,audit=bind_rows(audit),timestamp=timestamp,missing=missing,rec=rec,sampling=data.frame(Month=m,Raw=raw_n,Eligible=N,Sample=n,Sampling_Weight=N/n,Train=nt,Validation=nv,Test=n-nt-nv))
  }
  monthly <- lapply(1:12,function(m) { progress("Processing month ",m); a <- prepare_month(m); gc(); a })
  collect <- function(name) bind_rows(lapply(monthly,`[[`,name))
  all_sample <- collect("data"); sampling <- collect("sampling")
  monthly_cleaning <- collect("audit")
  cleansing <- monthly_cleaning %>% group_by(Step,Rule) %>% summarise(Removed=sum(Removed),Remaining=sum(Remaining),.groups="drop") %>% arrange(Step) %>% mutate(Removed_Pct=100*Removed/first(Remaining),Remaining_Pct=100*Remaining/first(Remaining))
  stopifnot(sum(cleansing$Removed)==sum(sampling$Raw)-sum(sampling$Eligible),!anyDuplicated(all_sample$.id))
  train <- all_sample[all_sample$.split=="Train",,drop=FALSE]
  timestamp <- collect("timestamp"); rec <- collect("rec"); raw_missing <- collect("missing")
  summary_data <- summarise(sampling,across(c(Raw,Eligible,Sample,Train,Validation,Test),sum))
  saveRDS(train,cache_files[1])
  saveRDS(all_sample[all_sample$.split=="Validation",,drop=FALSE],cache_files[2])
  saveRDS(all_sample[all_sample$.split=="Test",,drop=FALSE],cache_files[3])
  saveRDS(zones,cache_files[4])
  saveRDS(list(summary_data=summary_data,cleansing=cleansing,monthly_cleaning=monthly_cleaning,
    sampling=sampling,timestamp=timestamp,rec=rec,raw_missing=raw_missing),cache_files[5])
  rm(all_sample,monthly); gc()
  progress("Sample cache and cleansing audit saved")
}
stopifnot(nrow(train)==180000L, all(train$.split=="Train"),
          !anyDuplicated(train$.id), all(is.finite(train$tip_amount)&train$tip_amount>=0),
          all(is.finite(train$pre_tip_amount)&train$pre_tip_amount>0),
          all(is.finite(train$sampling_weight)&train$sampling_weight>0),
          all(abs(pre_tip(train)-train$pre_tip_amount)<1e-7),
          all(1:12 %in% train$pickup_month))
show_table(summary_data)
show_table(cleansing,5)
show_table(sampling)
show_table(summarise(timestamp,across(c(Raw_N,Current_Removed,Korea_Removed),sum)))

# ====================================================================
# features
# ====================================================================
progress("features")
make_features <- function(x,zones,auxiliary=NULL) {
  x <- x %>% left_join(zones %>% transmute(PULocationID=LocationID,pickup_borough=Borough,pickup_zone=Zone),by="PULocationID") %>% left_join(zones %>% transmute(DOLocationID=LocationID,dropoff_borough=Borough,dropoff_zone=Zone),by="DOLocationID")
  p <- clock_time(x$tpep_pickup_datetime)
  boroughs <- c("Bronx","Brooklyn","Manhattan","Queens","Staten Island")
  x <- x %>% mutate(
    pickup_hour=hour(p),pickup_day=as.character(wday(p,label=TRUE,abbr=FALSE,week_start=1,locale="C")),
    day_type=ifelse(wday(p,week_start=1)>=6,"Weekend","Weekday"),
    time_period=cut(pickup_hour,c(-1,5,9,15,19,23),labels=c("Late Night","Morning","Midday","Evening","Night")),
    pickup_quarter=(pickup_month-1)%/%3+1,season=c("Winter","Spring","Summer","Fall")[(pickup_month%%12)%/%3+1],
    airport_pickup=as.integer(PULocationID %in% c(1,132,138)),airport_dropoff=as.integer(DOLocationID %in% c(1,132,138)),
    airport_trip=as.integer(airport_pickup+airport_dropoff>0),airport_direction=paste(airport_pickup,airport_dropoff,sep="_"),
    route_borough=paste(pickup_borough,dropoff_borough,sep=" -> "),route_zone=paste(PULocationID,DOLocationID,sep=" -> "),
    route_simple=case_when(pickup_borough==dropoff_borough~"Within borough",pickup_borough=="Manhattan"~"From Manhattan",dropoff_borough=="Manhattan"~"To Manhattan",TRUE~"Other interborough"),
    same_borough=ifelse(pickup_borough %in% boroughs & dropoff_borough %in% boroughs,as.integer(pickup_borough==dropoff_borough),NA_integer_),
    toll_flag=as.integer(tolls_amount>0),non_fare_amount=pre_tip_amount-fare_amount,non_fare_ratio=non_fare_amount/pre_tip_amount,
    fare_share=fare_amount/pre_tip_amount,toll_share=tolls_amount/pre_tip_amount,
    fare_band=cut(pre_tip_amount,c(0,10,20,30,50,75,100,Inf),include.lowest=TRUE),
    weekend_hour=paste(day_type,pickup_hour,sep="_"),vendor_airport=paste(VendorID,airport_direction,sep="_"),
    holiday_flag=as.integer(as.Date(p,tz="UTC") %in% as.Date(c("2024-01-01","2024-01-15","2024-02-19","2024-05-27","2024-06-19","2024-07-04","2024-09-02","2024-10-14","2024-11-11","2024-11-28","2024-12-25"))),
    tip_percentage=100*tip_amount/pre_tip_amount,tip_given=as.integer(tip_amount>0))
  if(is.null(auxiliary)) auxiliary <- list(fare=lm(fare_amount~log1p(trip_distance)+log1p(trip_duration),data=x),duration=lm(log1p(trip_duration)~log1p(trip_distance),data=x))
  x$late_night <- as.integer(x$pickup_hour<6)
  x$fare_excluding_tolls <- x$pre_tip_amount-x$tolls_amount
  x$fare_per_passenger <- x$pre_tip_amount/x$passenger_count
  x$fare_premium <- x$fare_amount-predict(auxiliary$fare,newdata=x)
  x$duration_residual <- log1p(x$trip_duration)-predict(auxiliary$duration,newdata=x)
  list(data=x,auxiliary=auxiliary)
}
features <- make_features(train,zones); d <- features$data
numeric_vars <- c("pre_tip_amount","fare_amount","extra","mta_tax","tolls_amount","improvement_surcharge","congestion_surcharge","Airport_fee","trip_distance","trip_duration","average_speed","fare_per_mile","fare_per_minute","non_fare_amount","non_fare_ratio","fare_share","toll_share","fare_premium","duration_residual")
factor_vars <- c("VendorID","passenger_count","pickup_month","pickup_hour","pickup_day","day_type","time_period","pickup_borough","dropoff_borough","PULocationID","DOLocationID","airport_pickup","airport_dropoff","airport_trip","same_borough","toll_flag","route_borough","route_zone","route_simple","airport_direction","fare_band","pickup_quarter","season","weekend_hour","vendor_airport","holiday_flag","dst_flag")
numeric_vars <- c(numeric_vars,"fare_excluding_tolls","fare_per_passenger")
factor_vars <- c(factor_vars,"late_night")
candidates <- c(numeric_vars,factor_vars)
stopifnot(!any(c("tip_amount","total_amount","tip_percentage","tip_given","fare_reconciliation_error") %in% candidates))

# ====================================================================
# preprocessing
# ====================================================================
progress("preprocessing")
# Learn eligibility and preprocessing rules from Train only; no final feature selection.
fit_preprocessing <- function(x) {
  rules <- list()
  for(v in numeric_vars) {
    a <- as.numeric(x[[v]]); a[!is.finite(a)] <- NA_real_
    if(all(is.na(a))) next
    med <- median(a,na.rm=TRUE); a[is.na(a)] <- med
    if(length(unique(a))<2 || max(table(a))/length(a)>=.995) next
    rules[[v]] <- list(type="numeric",median=med)
  }
  for(v in factor_vars) {
    a <- as.character(x[[v]]); a[is.na(a)] <- "Unknown"
    freq <- sort(table(a),decreasing=TRUE); keep <- names(freq)[freq>=MIN_LEVEL]
    if(v %in% c("PULocationID","DOLocationID")) keep <- head(keep,40)
    if(v=="route_zone") keep <- head(keep,60)
    if(!length(keep)) next
    b <- ifelse(a %in% keep,a,"Other"); freq2 <- sort(table(b),decreasing=TRUE)
    if(length(freq2)<2 || max(freq2)/sum(freq2)>=.995) next
    if("Other" %in% names(freq2) && freq2[["Other"]]<MIN_LEVEL) { b[b=="Other"] <- names(freq2)[1]; freq2 <- sort(table(b),decreasing=TRUE) }
    if(length(freq2)<2) next
    lev <- names(freq2)
    rules[[v]] <- list(type="factor",keep=intersect(keep,lev),levels=lev,fallback=if("Other" %in% lev) "Other" else lev[1])
  }
  rules
}
rules <- fit_preprocessing(d)
preprocess_audit <- bind_rows(lapply(candidates,function(v) {
  r <- rules[[v]]
  data.frame(Variable=v,Type=if(v %in% numeric_vars) "Numeric" else "Categorical",Usable=!is.null(r),Training_Median=if(!is.null(r)&&r$type=="numeric") r$median else NA_real_,Retained_Levels=if(!is.null(r)&&r$type=="factor") length(r$levels) else NA_integer_,Fallback=if(!is.null(r)&&r$type=="factor") r$fallback else NA_character_)
}))
show_table(preprocess_audit)

# ====================================================================
# descriptive
# ====================================================================
progress("descriptive")
profile <- function(v) {
  a <- d[[v]]; ok <- is.finite(a); z <- a[ok]; s <- sd(z)
  q <- if(length(z)) quantile(z,c(0,.01,.05,.25,.5,.75,.95,.99,1),names=FALSE) else rep(NA_real_,9)
  data.frame(Variable=v,N=length(a),Missing=sum(is.na(a)),Nonfinite=sum(!ok & !is.na(a)),Weighted_Mean=if(length(z)) weighted.mean(z,d$sampling_weight[ok]) else NA_real_,SD=s,Min=q[1],P01=q[2],P05=q[3],P25=q[4],Median=q[5],P75=q[6],P95=q[7],P99=q[8],Max=q[9],Skewness=if(is.finite(s)&&s>0) mean((z-mean(z))^3)/s^3 else NA_real_,Excess_Kurtosis=if(is.finite(s)&&s>0) mean((z-mean(z))^4)/s^4-3 else NA_real_)
}
stats <- bind_rows(lapply(c("tip_amount","tip_percentage",numeric_vars),profile))
show_table(stats %>% select(Variable,Weighted_Mean,SD,Median,P95,P99,Max))
flags <- list(Duration_Over20h=d$trip_duration>=1200,Duration_Over6h=d$trip_duration>360,Duration_Under1min=d$trip_duration<1,Distance_Under01mi=d$trip_distance<.1,Speed_Over100=d$average_speed>100,Fare_Per_Mile_Over50=d$fare_per_mile>50,Fare_Per_Minute_Over10=d$fare_per_minute>10,Reconciliation_Over005=d$fare_reconciliation_error>.05000001,Zero_Tip=d$tip_amount==0,Tip_Over50=d$tip_amount>50,Tip_Rate_Over100=d$tip_percentage>100)
quality <- bind_rows(lapply(names(flags),function(v) { f <- flags[[v]] %in% TRUE; data.frame(Flag=v,N=sum(f),Sample_Pct=100*mean(f),Weighted_Pct=100*weighted.mean(f,d$sampling_weight)) }))
show_table(quality)
# Calculate weighted means using the original monthly counts before summing N.
reconciliation <- rec %>%
  group_by(VendorID) %>%
  summarise(
    Match_Pct = weighted.mean(Match_Pct, N),
    Mean_Absolute_Difference = weighted.mean(Mean_Absolute_Difference, N),
    N = sum(N),
    .groups = "drop"
  ) %>%
  select(VendorID, N, Match_Pct, Mean_Absolute_Difference)
show_table(reconciliation,5)

# ====================================================================
# groups
# ====================================================================
progress("groups")
group_eda <- function(vars=character(), data=d) {
  (if(length(vars)) group_by(data,across(all_of(vars))) else ungroup(data)) %>% summarise(N=n(),Weight_Sum=sum(sampling_weight),Mean_Fare=weighted.mean(pre_tip_amount,sampling_weight),Mean_Tip=weighted.mean(tip_amount,sampling_weight),Median_Tip=median(tip_amount),Mean_Tip_Rate_Pct=weighted.mean(tip_percentage,sampling_weight),Zero_Tip_Pct=100*weighted.mean(tip_amount==0,sampling_weight),Tip_Over50_Pct=100*weighted.mean(tip_amount>50,sampling_weight),Tip_Rate_Over100_Pct=100*weighted.mean(tip_percentage>100,sampling_weight),.groups="drop") %>% mutate(Weighted_Share_Pct=100*Weight_Sum/sum(Weight_Sum))
}
d$tip_band <- cut(d$tip_amount,c(-Inf,0,1,2,5,10,20,50,Inf),include.lowest=TRUE)
d$tip_rate_band <- cut(d$tip_percentage,c(-Inf,0,5,10,15,20,25,30,50,100,Inf),include.lowest=TRUE)
d$distance_band <- cut(d$trip_distance,c(0,1,2,5,10,20,50,Inf),include.lowest=TRUE)
d$duration_band <- cut(d$trip_duration,c(0,5,10,20,30,60,120,360,Inf),include.lowest=TRUE)
d$Tip_Class <- ifelse(d$tip_amount==0,"Zero",ifelse(abs(d$tip_amount-round(d$tip_amount))<.005,"Positive integer","Other positive"))
overall <- group_eda(); tip <- group_eda("tip_band")
show_table(overall)
p <- ggplot(tip,aes(tip_band,Weighted_Share_Pct))+geom_col(fill=blue)+labs(title="Distribution of recorded tips",x="Tip amount (USD; right-closed intervals)",y="Weighted share (%)")
p <- p + labs(caption="Broad training population | 2024 eligible standard-rate credit-card trips")
ggsave(file.path(plot_dir,"01_groups.png"), plot=p, width=9, height=4.5, dpi=150)

# ====================================================================
# insight-fare
# ====================================================================
progress("insight-fare")
fare <- group_eda("fare_band")
show_table(fare %>% select(fare_band,N,Mean_Fare,Mean_Tip,Mean_Tip_Rate_Pct,Zero_Tip_Pct))
p <- ggplot(fare,aes(fare_band,Mean_Tip))+geom_col(fill=blue)+labs(title="Mean tip by pre-tip fare band",x="Pre-tip fare (USD)",y="Mean tip (USD)")
p <- p + labs(caption="Broad training population | 2024 eligible standard-rate credit-card trips")
ggsave(file.path(plot_dir,"02_insight-fare.png"), plot=p, width=9, height=4.5, dpi=150)
p <- ggplot(fare,aes(fare_band,group=1))+geom_line(aes(y=Mean_Tip_Rate_Pct,colour="Mean tip rate"),linewidth=1)+geom_point(aes(y=Mean_Tip_Rate_Pct,colour="Mean tip rate"))+geom_line(aes(y=Zero_Tip_Pct,colour="Recorded zero-tip share"),linewidth=1)+geom_point(aes(y=Zero_Tip_Pct,colour="Recorded zero-tip share"))+scale_colour_manual(values=c("Mean tip rate"=blue,"Recorded zero-tip share"="#A84540"))+labs(title="Tip rate and recorded zero-tip share",x="Pre-tip fare (USD)",y="Percent",colour=NULL)
p <- p + labs(caption="Broad training population | 2024 eligible standard-rate credit-card trips")
ggsave(file.path(plot_dir,"03_insight-fare.png"), plot=p, width=9, height=4.5, dpi=150)

# ====================================================================
# insight-time
# ====================================================================
progress("insight-time")
time <- group_eda(c("time_period","day_type")); months <- group_eda("pickup_month")
show_table(time %>% select(time_period,day_type,N,Mean_Tip,Mean_Tip_Rate_Pct,Zero_Tip_Pct))
p <- ggplot(time,aes(time_period,Zero_Tip_Pct,fill=day_type))+geom_col(position="dodge")+scale_fill_manual(values=c(Weekday=blue,Weekend=lightblue))+labs(title="Recorded zero-tip share by time and day type",x=NULL,y="Weighted share (%)",fill=NULL)
p <- p + labs(caption="Broad training population | 2024 eligible standard-rate credit-card trips")
ggsave(file.path(plot_dir,"04_insight-time.png"), plot=p, width=9, height=4.5, dpi=150)
p <- ggplot(months,aes(pickup_month,Zero_Tip_Pct))+geom_line(colour=blue,linewidth=1)+geom_point(colour=blue)+scale_x_continuous(breaks=1:12,labels=month.abb)+labs(title="Monthly recorded zero-tip share",x=NULL,y="Weighted share (%)")
p <- p + labs(caption="Broad training population | 2024 eligible standard-rate credit-card trips")
ggsave(file.path(plot_dir,"05_insight-time.png"), plot=p, width=9, height=4.5, dpi=150)

# ====================================================================
# insight-airport
# ====================================================================
progress("insight-airport")
airport <- group_eda("airport_direction")
airport_fare <- group_eda(c("fare_band","airport_direction"))
labels_airport <- c("0_0"="Neither endpoint","0_1"="To airport","1_0"="From airport","1_1"="Both endpoints")
airport$Direction <- unname(labels_airport[airport$airport_direction])
common_band <- airport_fare %>% filter(as.character(fare_band)=="(50,75]",airport_direction %in% c("0_1","1_0")) %>% mutate(Direction=unname(labels_airport[airport_direction]))
show_table(airport %>% select(Direction,N,Mean_Fare,Mean_Tip,Mean_Tip_Rate_Pct))
show_table(common_band %>% select(Direction,N,Mean_Fare,Mean_Tip,Mean_Tip_Rate_Pct))
p <- ggplot(airport,aes(Direction,Mean_Tip))+geom_col(fill=blue)+labs(title="Mean tip by airport trip direction",x=NULL,y="Mean tip (USD)")
p <- p + labs(caption="Broad training population | 2024 eligible standard-rate credit-card trips")
ggsave(file.path(plot_dir,"06_insight-airport.png"), plot=p, width=9, height=4.5, dpi=150)
p <- ggplot(common_band,aes(Direction,Mean_Tip_Rate_Pct))+geom_col(fill=blue,width=.55)+labs(title="Mean tip rate within the $50–75 fare band",x=NULL,y="Mean tip rate (%)")
p <- p + labs(caption="Broad training population | 2024 eligible standard-rate credit-card trips")
ggsave(file.path(plot_dir,"07_insight-airport.png"), plot=p, width=9, height=4.5, dpi=150)

# ====================================================================
# correlations
# ====================================================================
progress("correlations")
cor_eda <- function(method) {
  bind_rows(lapply(combn(c("tip_amount",numeric_vars),2,simplify=FALSE),function(pair) {
    a <- d[[pair[1]]]; b <- d[[pair[2]]]; ok <- is.finite(a)&is.finite(b)
    r <- if(sum(ok)>2 && sd(a[ok])>0 && sd(b[ok])>0) cor(a[ok],b[ok],method=method) else NA_real_
    data.frame(Variable_1=pair[1],Variable_2=pair[2],N=sum(ok),Correlation=r,High_Abs_Correlation=is.finite(r)&&abs(r)>=.9,Method=method)
  })) %>% arrange(desc(abs(Correlation)))
}
pearson <- cor_eda("pearson"); spearman <- cor_eda("spearman")
target_cor <- bind_rows(pearson,spearman) %>% filter(Variable_1=="tip_amount")
show_table(target_cor)
p <- ggplot(target_cor %>% filter(is.finite(Correlation)),aes(reorder(Variable_2,Correlation),Correlation,fill=Method))+geom_col(position="dodge")+coord_flip()+scale_fill_manual(values=c(pearson=blue,spearman=lightblue))+labs(title="Unweighted correlations with tip amount",x=NULL,y="Correlation",fill=NULL)
p <- p + labs(caption="Broad training population | 2024 eligible standard-rate credit-card trips")
ggsave(file.path(plot_dir,"08_correlations.png"), plot=p, width=9, height=4.5, dpi=150)
high_cor <- bind_rows(pearson,spearman) %>% filter(Variable_1!="tip_amount",High_Abs_Correlation)
show_table(high_cor)

# ====================================================================
# appendix
# ====================================================================
progress("appendix")
groups <- list(Overall=overall,Monthly=months,Quarter=group_eda("pickup_quarter"),Season=group_eda("season"),Vendor=group_eda("VendorID"),Hour=group_eda("pickup_hour"),Day=group_eda("pickup_day"),Time_and_Day=time,Fare_Band=fare,Distance_Band=group_eda("distance_band"),Duration_Band=group_eda("duration_band"),Route=group_eda("route_borough"),Airport=airport,Passenger=group_eda("passenger_count"),Toll=group_eda("toll_flag"),Tip_Type=group_eda("Tip_Class"),Tip_Amount_Distribution=tip,Tip_Rate_Distribution=group_eda("tip_rate_band"),Fare_Vendor=group_eda(c("fare_band","VendorID")),Fare_Airport=airport_fare)
category_counts <- bind_rows(lapply(factor_vars,function(v) {
  a <- as.character(d[[v]]); a[is.na(a)] <- "Unknown"
  data.frame(Level=a,w=d$sampling_weight) %>% group_by(Level) %>% summarise(N=n(),Weight_Sum=sum(w),.groups="drop") %>% mutate(Variable=v,Sample_Pct=100*N/sum(N),Weighted_Pct=100*Weight_Sum/sum(Weight_Sum)) %>% arrange(desc(N))
}))
dictionary <- data.frame(Variable=names(d),Origin=ifelse(names(d) %in% original,"Original","Derived / metadata"),Role=ifelse(names(d)=="tip_amount","Target",ifelse(names(d) %in% candidates,"Candidate predictor","EDA/QC or metadata")),Usable=names(d) %in% names(rules))
dictionary$Final_Predictor <- dictionary$Variable=="pre_tip_amount"
show_table(groups$Vendor); show_table(groups$Distance_Band); show_table(groups$Duration_Band); show_table(head(arrange(groups$Route,desc(N)),10))

# ====================================================================
# Focused prediction population and exploratory selection evidence
# ====================================================================
progress("focused-population")
# This is an application scope, not an additional data-cleansing exclusion.
# The $20 cutoff was selected during model development, not before EDA.
# Keep every eligible tip, including zeros and unusual positive tips.
focused <- d[d$pre_tip_amount<=FARE_LIMIT,,drop=FALSE]
above <- d[d$pre_tip_amount>FARE_LIMIT,,drop=FALSE]
stopifnot(nrow(focused)>2, nrow(focused)+nrow(above)==nrow(d),
          all(1:12 %in% focused$pickup_month))
focus_profile <- function(x,label) {
  data.frame(Population=label,N=nrow(x),Sample_Share_Pct=100*nrow(x)/nrow(d),
    Weighted_Share_Pct=100*sum(x$sampling_weight)/sum(d$sampling_weight),
    Mean_Fare=weighted.mean(x$pre_tip_amount,x$sampling_weight),
    Mean_Tip=weighted.mean(x$tip_amount,x$sampling_weight),
    Median_Tip=median(x$tip_amount),SD_Tip=sd(x$tip_amount),IQR_Tip=IQR(x$tip_amount),
    P95_Tip=unname(quantile(x$tip_amount,.95)),P99_Tip=unname(quantile(x$tip_amount,.99)),
    Max_Tip=max(x$tip_amount),Zero_Tip_Pct=100*weighted.mean(x$tip_amount==0,x$sampling_weight),
    Mean_Tip_Rate_Pct=weighted.mean(x$tip_percentage,x$sampling_weight),
    Pearson=cor(x$pre_tip_amount,x$tip_amount),
    Spearman=cor(x$pre_tip_amount,x$tip_amount,method="spearman"))
}
population_comparison <- bind_rows(focus_profile(d,"All eligible trips"),
  focus_profile(focused,"Pre-tip fare <= $20"),focus_profile(above,"Pre-tip fare > $20"))
monthly_coverage <- d %>% group_by(pickup_month) %>% summarise(
  Eligible_N=n(),Focused_N=sum(pre_tip_amount<=FARE_LIMIT),
  Sample_Share_Pct=100*mean(pre_tip_amount<=FARE_LIMIT),
  Weighted_Share_Pct=100*weighted.mean(pre_tip_amount<=FARE_LIMIT,sampling_weight),.groups="drop")
focused$fare_subband <- cut(focused$pre_tip_amount,c(0,10,12.5,15,17.5,20),include.lowest=TRUE)
focused_groups <- list(Overall=group_eda(data=focused),Monthly=group_eda("pickup_month",focused),
  Fare_Band=group_eda("fare_subband",focused),Time_and_Day=group_eda(c("time_period","day_type"),focused),
  Tip_Distribution=group_eda("tip_band",focused),Vendor=group_eda("VendorID",focused),
  Route=group_eda("route_borough",focused),Pickup_Zone=group_eda("pickup_zone",focused),
  Dropoff_Zone=group_eda("dropoff_zone",focused))
focused_stats <- bind_rows(lapply(c("tip_amount","tip_percentage",numeric_vars),function(v) {
  a <- focused[[v]]; ok <- is.finite(a); z <- a[ok]
  data.frame(Variable=v,N=length(a),Finite_N=sum(ok),
    Weighted_Mean=if(length(z)) weighted.mean(z,focused$sampling_weight[ok]) else NA_real_,
    SD=if(length(z)>1) sd(z) else NA_real_,Median=if(length(z)) median(z) else NA_real_,
    P95=if(length(z)) unname(quantile(z,.95)) else NA_real_,
    P99=if(length(z)) unname(quantile(z,.99)) else NA_real_,Max=if(length(z)) max(z) else NA_real_)
}))
focused_cor <- bind_rows(lapply(c("pearson","spearman"),function(method) {
  bind_rows(lapply(numeric_vars,function(v) {
    a <- focused[[v]]; b <- focused$tip_amount; ok <- is.finite(a)&is.finite(b)
    data.frame(Variable=v,Method=method,N=sum(ok),Correlation=if(sum(ok)>2 && sd(a[ok])>0 && sd(b[ok])>0) cor(a[ok],b[ok],method=method) else NA_real_)
  }))
}))
# Import historical selection results when supplied with the project. Do not
# rerun the search, and do not substitute development scores for test scores.
read_search <- function(name,columns) {
  path <- file.path(SEARCH_DIR,name)
  if(!file.exists(path)) return(NULL)
  z <- read.csv(path,check.names=FALSE,stringsAsFactors=FALSE)
  if(!all(columns %in% names(z))) stop("Unexpected search CSV columns: ",name)
  z
}
search_pop <- read_search("Population_Search.csv",c("Scope","Train_N","Best_Inner_RMSE","Inner_Pass"))
search_uni <- read_search("Univariate_Results.csv",c("Scope","Key","Formula","RMSE","MAE","R2","Parameters"))
selection_tables <- list(Decision=data.frame(Scope="FARE_LE20",Formula="tip_amount ~ pre_tip_amount",
  Reason="Broadest qualifying scope in the completed exploratory inner search; one directly interpretable fare predictor. Final evaluation is reported in the companion regression script."))
if(!is.null(search_pop)) {
  stopifnot(sum(search_pop$Scope=="FARE_LE20")==1,
    search_pop$Train_N[search_pop$Scope=="FARE_LE20"]==nrow(focused))
  selection_tables$Population_Search <- search_pop
}
if(!is.null(search_uni)) {
  u <- search_uni[search_uni$Scope=="FARE_LE20",,drop=FALSE]
  stopifnot(any(u$Key=="pre_tip_amount"))
  selection_tables$Focused_Univariate <- u[order(u$RMSE),,drop=FALSE]
  selection_tables$Fare_Comparison <- u[u$Key %in% c("pre_tip_amount","fare_excluding_tolls"),,drop=FALSE]
}
selection_tables$Source_Availability <- data.frame(File=c("Population_Search.csv","Univariate_Results.csv"),Available=c(!is.null(search_pop),!is.null(search_uni)))
show_table(population_comparison,6)
show_table(monthly_coverage)

# Focused figures. The existing eight figures remain broad-population figures.
p <- ggplot(monthly_coverage,aes(pickup_month,Sample_Share_Pct))+geom_line(colour=blue)+geom_point(colour=blue)+
  scale_x_continuous(breaks=1:12,labels=month.abb)+labs(title="Focused population coverage by month",x=NULL,y="Training sample share (%)")
ggsave(file.path(plot_dir,"09_focused_coverage.png"),p,width=9,height=4.5,dpi=150)
p <- ggplot(focused_groups$Fare_Band,aes(fare_subband,Mean_Tip))+geom_col(fill=blue)+
  labs(title="Mean tip within the focused fare range",x="Pre-tip fare (USD)",y="Weighted mean tip (USD)")
ggsave(file.path(plot_dir,"10_focused_fare.png"),p,width=9,height=4.5,dpi=150)
p <- ggplot(focused_groups$Tip_Distribution,aes(tip_band,Weighted_Share_Pct))+geom_col(fill=blue)+
  labs(title="Recorded tip distribution: pre-tip fare <= $20",x="Tip amount (USD)",y="Weighted share (%)")
ggsave(file.path(plot_dir,"11_focused_tip_distribution.png"),p,width=9,height=4.5,dpi=150)
p <- ggplot(focused_groups$Time_and_Day,aes(time_period,Zero_Tip_Pct,fill=day_type))+geom_col(position="dodge")+
  scale_fill_manual(values=c(Weekday=blue,Weekend=lightblue))+labs(title="Recorded zero-tip share in focused trips",x=NULL,y="Weighted share (%)",fill=NULL)
ggsave(file.path(plot_dir,"12_focused_time.png"),p,width=9,height=4.5,dpi=150)

# ====================================================================
# Outlier and influence review (training only; no rows removed)
# ====================================================================
progress("outlier-review")
iqr_review <- bind_rows(lapply(list(Broad=d,Focused=focused),function(x) {
  bind_rows(lapply(c("tip_amount","pre_tip_amount","trip_duration","trip_distance"),function(v) {
    a <- x[[v]]; q <- quantile(a,c(.25,.75)); iq <- IQR(a)
    data.frame(Variable=v,N=length(a),Lower=unname(q[1]-1.5*iq),Upper=unname(q[2]+1.5*iq),
      IQR_Flagged=sum(a<q[1]-1.5*iq|a>q[2]+1.5*iq),
      Extreme_IQR_Flagged=sum(a<q[1]-3*iq|a>q[2]+3*iq))
  }))
}),.id="Population")
# The fixed OLS formula is used solely to identify influential training records.
# Model fitting, sensitivity cases and validation are reported in the companion script.
influence_review <- function(x,label) {
  f <- lm(tip_amount~pre_tip_amount,data=x,na.action=na.fail)
  n <- nobs(f); p <- f$rank; cd <- cooks.distance(f); h <- hatvalues(f); rs <- rstudent(f)
  e <- residuals(f); j <- head(order(cd,decreasing=TRUE,na.last=NA),20L)
  list(summary=data.frame(Population=label,N=n,Cook_Threshold=4/n,
    Cook_Over4n=sum(cd>4/n,na.rm=TRUE),Cook_Over1=sum(cd>1,na.rm=TRUE),Max_Cook=max(cd,na.rm=TRUE),
    Studentized_Over3=sum(abs(rs)>3,na.rm=TRUE),High_Leverage=sum(h>3*p/n,na.rm=TRUE),
    Removed_N=0L),records=data.frame(Population=label,ID=x$.id[j],Fare=x$pre_tip_amount[j],
    Tip=x$tip_amount[j],Predicted=fitted(f)[j],Residual=e[j],Cook_D=cd[j],
    Studentized=rs[j],Leverage=h[j],SSE_Share_Pct=100*e[j]^2/sum(e^2),
    Reconciliation_Error=x$fare_reconciliation_error[j],Duration_Min=x$trip_duration[j]))
}
review_broad <- influence_review(d,"Broad")
review_focus <- influence_review(focused,"Focused")
influence_summary <- bind_rows(review_broad$summary,review_focus$summary)
influence_records <- bind_rows(review_broad$records,review_focus$records)
show_table(influence_summary,6)
# Review unusually large tips against fare reconciliation, without automatic deletion.
large_tips <- focused %>% filter(tip_amount>50 | tip_percentage>100) %>%
  select(.id,pickup_month,VendorID,pre_tip_amount,tip_amount,tip_percentage,trip_duration,fare_reconciliation_error) %>% arrange(desc(tip_amount))
analysis_notes <- data.frame(Note=c(
  "Broad EDA: all eligible 2024 standard-rate credit-card Yellow Taxi trips; not all NYC taxi trips.",
  "Focused prediction scope: reconstructed pre-tip fare <= $20, chosen during exploratory model development.",
  "The $20 restriction is not data cleansing. All eligible tips within this scope are retained.",
  "The prediction model applies at trip completion before tip entry, not before pickup.",
  "Sampling weights reflect monthly sampling fractions. Group means and proportions are weighted; SD, medians, quantiles and correlations are unweighted.",
  "Zero recorded card tip does not establish that no cash tip was given. Cash payments are excluded.",
  "The vendor-specific fare reconstruction is empirical, not a verified payment-terminal tip base.",
  "Auxiliary fare and duration residuals use the same unweighted equations as the exploratory search; they are not final predictors.",
  "Tip amount, tip rate, tip indicator, total amount and reconciliation error are not predictors.",
  "Cook distance and IQR flags identify unusual observations, not confirmed data errors. No automatic outlier removal is performed.",
  "Tipping associations are descriptive, not causal. Airport comparisons are restricted to standard-rate card trips; the $50-75 comparison does not fully control fare or other confounders.",
  "Historical search results are development evidence. Conditional CV and previously inspected validation are not independent test results.",
  "Only the training partition is read for EDA. The final regression script reports performance and assumption diagnostics."
))

# Export broad and focused analyses together. Existing cache is unchanged.
tables <- list("Data Cleansing"=list(Summary=summary_data,Cleansing=cleansing,Monthly_Cleansing=monthly_cleaning,Sampling=sampling,Timestamp_Check=timestamp,Raw_Missing=raw_missing,Fare_Reconciliation=rec,Annual_Fare_Reconciliation=reconciliation,Training_Quality_Flags=quality),"Variables and Statistics"=list(Dictionary=dictionary,Preprocessing_Audit=preprocess_audit,Descriptive_Statistics=stats,Category_Frequencies=category_counts),"Tipping Behavior"=groups,"Relationships"=list(Target_Associations=target_cor,Pearson=pearson,Spearman=spearman,High_Correlation=high_cor))
tables[["Focused Population"]] <- c(list(Population_Comparison=population_comparison,Monthly_Coverage=monthly_coverage,Statistics=focused_stats,Target_Correlations=focused_cor),focused_groups)
tables[["Selection Evidence"]] <- selection_tables
tables[["Outlier Review"]] <- list(IQR=iqr_review,Influence_Summary=influence_summary,Top_Influential_Records=influence_records,Large_Tip_Review=large_tips)
tables[["Analysis Notes"]] <- list(Notes=analysis_notes)
wb <- openxlsx::createWorkbook()
header <- openxlsx::createStyle(fgFill=navy,fontColour="#FFFFFF",textDecoration="bold",wrapText=TRUE)
for(sheet in names(tables)) {
  openxlsx::addWorksheet(wb,sheet,gridLines=FALSE); at <- 1L; maxcol <- 1L
  for(section in names(tables[[sheet]])) {
    tab <- tables[[sheet]][[section]]
    for(j in seq_along(tab)) if(is.factor(tab[[j]])) tab[[j]] <- as.character(tab[[j]])
    openxlsx::writeData(wb,sheet,section,startRow=at,colNames=FALSE)
    openxlsx::writeData(wb,sheet,tab,startRow=at+1L,headerStyle=header)
    if(nrow(tab)>0) for(k in seq_along(tab)) if(is.numeric(tab[[k]])) {
      fmt <- if(grepl("^(N|.*_N|Raw|Eligible|Sample|Train|Validation|Test|Removed|Remaining|Month|Step|pickup_month|VendorID|Parameters|.*Flagged|Cook_Over4n|Cook_Over1|High_Leverage|Studentized_Over3)$",names(tab)[k])) "#,##0" else if(grepl("Cook|Correlation|RMSE|MAE|R2",names(tab)[k])) "0.000000" else "0.0000"
      openxlsx::addStyle(wb,sheet,openxlsx::createStyle(numFmt=fmt),rows=seq.int(at+2L,at+1L+nrow(tab)),cols=k,gridExpand=TRUE,stack=TRUE)
    }
    maxcol <- max(maxcol,ncol(tab)); at <- at+nrow(tab)+4L
  }
  openxlsx::setColWidths(wb,sheet,cols=seq_len(maxcol),widths=20)
}
openxlsx::saveWorkbook(wb,file.path(OUTPUT_DIR,"DS6306_EDA_Final_Results.xlsx"),overwrite=TRUE)

# ====================================================================
# session-info
# ====================================================================
saveRDS(tables,file.path(OUTPUT_DIR,"eda_report_tables.rds"))
progress("session-info")
sessionInfo()

progress("EDA complete: ",normalizePath(OUTPUT_DIR))
