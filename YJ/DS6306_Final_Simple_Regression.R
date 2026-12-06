# DS 6306 Final Project | Predicting NYC Yellow Taxi Tips (2024)
# Final submission: fixed population and simple ordinary least squares regression.
# Run after DS6306_Final_Project_EDA.R (or the compatible EDA submission script).
# The exploratory search is documented separately; it is not repeated here.
# All monetary amounts are in US dollars. No target trimming or prediction clipping.

# 01. Configuration -----------------------------------------------------
EDA_DIR <- 'output_DS6306_EDA/rds'
OUTPUT_DIR <- 'output_DS6306_Final_Simple_Regression'
SEED <- 6306L
K <- 5L
REPEATS <- 2L
RMSE_TARGET <- 2
MAE_TARGET <- 1.5
FARE_LIMIT <- 20
MODEL_FORMULA <- tip_amount ~ pre_tip_amount
# Optional: a separately acquired, eligible 2024 holdout RDS with the same
# preprocessing. Its provenance must be independently established BEFORE use.
# Do not supply the old sealed_test.rds or a previously inspected sample.
NEW_HOLDOUT <- ''
HOLDOUT_PROVENANCE <- ''
options(stringsAsFactors=FALSE, scipen=0, digits=7)
dir.create(OUTPUT_DIR, recursive=TRUE, showWarnings=FALSE)
if (!requireNamespace('openxlsx', quietly=TRUE)) {
  install.packages('openxlsx', repos='https://cloud.r-project.org')
}

# 02. Reuse the original EDA partitions ----------------------------------
# The companion EDA script reads the 12 Parquet files, validates the timestamps,
# cleans records, constructs fare, and samples 25,000 records per month.
# Only Train and the existing Validation are read. The old Test is not read.
paths <- file.path(EDA_DIR,c('train.rds','valid.rds','eda_audit.rds'))
if (any(!file.exists(paths))) stop('Missing EDA cache: ',paste(paths[!file.exists(paths)],collapse=', '))
train_all <- readRDS(paths[1]); valid_all <- readRDS(paths[2]); audit <- readRDS(paths[3])
check_data <- function(x) {
  stopifnot(is.data.frame(x), all(c('tip_amount','pre_tip_amount','pickup_month',
    'sampling_weight','tpep_pickup_datetime','tpep_dropoff_datetime','VendorID',
    'trip_distance','fare_amount','PULocationID','DOLocationID') %in% names(x)),
    all(is.finite(x$tip_amount) & x$tip_amount>=0),
    all(is.finite(x$pre_tip_amount) & x$pre_tip_amount>0),
    all(is.finite(x$sampling_weight) & x$sampling_weight>0),
    all(x$pickup_month %in% 1:12))
}
check_data(train_all); check_data(valid_all)
stopifnot(nrow(train_all)==180000L,nrow(valid_all)==60000L,
  all(train_all$.split=='Train'),all(valid_all$.split=='Validation'),
  !anyDuplicated(c(train_all$.id,valid_all$.id)))
# Reconstruct and verify the only predictor using fare components, not total-tip.
fare_base <- function(x) {
  common <- with(x, fare_amount+extra+mta_tax+tolls_amount+improvement_surcharge)
  ifelse(x$VendorID==1,common,ifelse(x$VendorID==2,
    common+x$congestion_surcharge+x$Airport_fee,NA_real_))
}
verify_fare <- function(x) {
  f <- fare_base(x)
  stopifnot(all(is.finite(f)), all(abs(f-x$pre_tip_amount)<1e-7))
}
verify_fare(train_all); verify_fare(valid_all)
# Scope was selected during exploratory development, not specified before EDA.
# Apply the same pre-tip rule to every partition. Keep all zero and high tips.
focus <- function(x) x[x$pre_tip_amount<=FARE_LIMIT,,drop=FALSE]
train <- focus(train_all); valid <- focus(valid_all)
stopifnot(nrow(train)>2,nrow(valid)>0,all(1:12 %in% train$pickup_month))
coverage <- function(x,z,name) data.frame(Partition=name,Eligible_N=nrow(x),
  Focused_N=nrow(z),Sample_Share_Pct=100*nrow(z)/nrow(x),
  Weighted_Share_Pct=100*sum(z$sampling_weight)/sum(x$sampling_weight))
population <- rbind(coverage(train_all,train,'Train'),coverage(valid_all,valid,'Validation'))
monthly <- do.call(rbind,lapply(1:12,function(m) {
  a <- train_all[train_all$pickup_month==m,]; b <- valid_all[valid_all$pickup_month==m,]
  rbind(cbind(Month=m,coverage(a,focus(a),'Train')),
        cbind(Month=m,coverage(b,focus(b),'Validation')))
}))

# 03. Focused EDA and variable selection evidence -------------------------
# The exploratory search compared 11 scopes and original/derived predictors.
# These historical values were verified from Univariate_Results.csv.
# They describe initial inner-validation search, not the present evaluation.
selection_evidence <- data.frame(Scope='FARE_LE20',
  Formula=c('tip_amount ~ fare_excluding_tolls','tip_amount ~ pre_tip_amount'),
  Inner_N=22015L,RMSE=c(1.75168597926766,1.7516887916883),
  MAE=c(.728496910967745,.728511220113319),
  Selected=c(FALSE,TRUE),Reason=c('Nearly identical performance','Simpler interpretation: total reconstructed pre-tip fare'))
profile <- function(x,name) data.frame(Variable=name,N=length(x),Mean=mean(x),SD=sd(x),
  Min=min(x),P25=unname(quantile(x,.25)),Median=median(x),P75=unname(quantile(x,.75)),
  P95=unname(quantile(x,.95)),P99=unname(quantile(x,.99)),Max=max(x))
statistics <- rbind(profile(train$tip_amount,'tip_amount'),profile(train$pre_tip_amount,'pre_tip_amount'))
association <- data.frame(Pearson=cor(train$pre_tip_amount,train$tip_amount),
  Spearman=cor(train$pre_tip_amount,train$tip_amount,method='spearman'),
  Zero_Tip_Pct=100*mean(train$tip_amount==0),
  Tip_Over50_N=sum(train$tip_amount>50))
# IQR identifies unusual values; it does not establish recording errors.
outlier_profile <- do.call(rbind,lapply(c('tip_amount','pre_tip_amount'),function(v) {
  x <- train[[v]]; q <- quantile(x,c(.25,.75)); iq <- IQR(x)
  lo <- q[1]-1.5*iq; hi <- q[2]+1.5*iq
  data.frame(Variable=v,Lower=unname(lo),Upper=unname(hi),Flagged=sum(x<lo|x>hi))
}))

# 04. Simple linear regression ------------------------------------------
# One predictor, two parameters (intercept and slope), ordinary least squares.
model <- lm(tip_amount ~ pre_tip_amount, data=train, na.action=na.fail)
print(summary(model)); print(confint(model))
coefficients_table <- function(f) {
  c <- summary(f)$coefficients; ci <- confint(f)
  data.frame(Term=rownames(c),Estimate=c[,1],Std_Error=c[,2],t_Value=c[,3],
    P_Value=c[,4],CI95_Lower=ci[,1],CI95_Upper=ci[,2],row.names=NULL)
}
# RMSE/MAE use original dollar outcomes, not transformed or capped outcomes.
score <- function(y,p,w=rep(1,length(y))) {
  stopifnot(length(y)==length(p),length(y)>0,all(is.finite(y)),all(is.finite(p)),all(is.finite(w)&w>0))
  e <- y-p; mse <- weighted.mean(e^2,w); v <- weighted.mean((y-weighted.mean(y,w))^2,w)
  data.frame(N=length(y),MSPE=mse,RMSE=sqrt(mse),MAE=weighted.mean(abs(e),w),
    R2=if(v>0) 1-mse/v else NA_real_,Bias=weighted.mean(-e,w),
    Negative_Predictions=sum(p<0),RMSE_PASS=sqrt(mse)<=RMSE_TARGET,
    MAE_PASS=weighted.mean(abs(e),w)<=MAE_TARGET,
    Both_PASS=sqrt(mse)<=RMSE_TARGET & weighted.mean(abs(e),w)<=MAE_TARGET)
}
evaluate <- function(f,x,name,method='OLS') {
  p <- predict(f,newdata=x)
  rbind(cbind(Model=method,Partition=name,Weighting='Unweighted',score(x$tip_amount,p)),
        cbind(Model=method,Partition=name,Weighting='Monthly weighted',score(x$tip_amount,p,x$sampling_weight)))
}
benchmark <- lm(tip_amount ~ 1,data=train)
performance <- rbind(evaluate(model,train,'Train'),evaluate(model,valid,'Existing Validation'),
  evaluate(benchmark,valid,'Existing Validation','Mean-only benchmark'))

# 05. Regression assumptions --------------------------------------------
# Base R implementations of RESET and studentized BP-style diagnostics.
# Large samples can reject small departures; inspect plots and effect sizes.
# Independence cannot be established by these tests. Repeated trips, drivers,
# or riders may be dependent; unique driver/rider IDs are unavailable.
diagnostics <- function(f) {
  n <- nobs(f); r <- residuals(f); y <- model.response(model.frame(f)); X <- model.matrix(f)
  p <- as.numeric(scale(fitted(f)))
  aug <- lm.fit(cbind(X,p^2,p^3),y)
  df <- aug$rank-f$rank; rss0 <- sum(r^2); rss1 <- sum(aug$residuals^2)
  reset_p <- if(df>0 && rss1>0) pf(max(0,(rss0-rss1)/df)/(rss1/(n-aug$rank)),df,n-aug$rank,lower.tail=FALSE) else NA_real_
  u <- r^2; bp <- lm.fit(X,u); tss <- sum((u-mean(u))^2)
  bp_p <- if(tss>0 && bp$rank>1) pchisq(max(0,n*(1-sum(bp$residuals^2)/tss)),bp$rank-1,lower.tail=FALSE) else NA_real_
  set.seed(SEED+80L); sw <- shapiro.test(sample(r,min(n,5000L)))$p.value
  z <- (r-mean(r))/sd(r); cd <- cooks.distance(f); h <- hatvalues(f)
  data.frame(N=n,Adjusted_R2=summary(f)$adj.r.squared,RESET_P=reset_p,BP_P=bp_p,
    Shapiro_P=sw,RESET_PASS=reset_p>=.05,BP_PASS=bp_p>=.05,Shapiro_PASS=sw>=.05,
    Residual_Mean=mean(r),Residual_SD=sd(r),Skewness=mean(z^3),Excess_Kurtosis=mean(z^4)-3,
    VIF=1,Cook_Over4n=sum(cd>4/n,na.rm=TRUE),Cook_Over1=sum(cd>1,na.rm=TRUE),
    High_Leverage=sum(h>3*f$rank/n,na.rm=TRUE),Max_Cook=max(cd,na.rm=TRUE))
}
# HC3 robust coefficient standard errors, computed using base matrix algebra.
# These address heteroskedasticity in inference, not prediction performance.
robust_hc3 <- function(f) {
  X <- model.matrix(f); h <- hatvalues(f); e <- residuals(f)
  B <- solve(crossprod(X)); V <- B %*% crossprod(X*(e/(1-h))) %*% B
  se <- sqrt(diag(V)); t <- coef(f)/se; df <- df.residual(f)
  data.frame(Term=names(coef(f)),Estimate=unname(coef(f)),HC3_SE=se,t_Value=unname(t),
    P_Value=2*pt(-abs(t),df),CI95_Lower=coef(f)-qt(.975,df)*se,
    CI95_Upper=coef(f)+qt(.975,df)*se,row.names=NULL)
}
train_diag <- diagnostics(model)

# 06. Cook's Distance and outlier sensitivity ----------------------------
# Only fitting rows may be excluded in sensitivity models. All evaluation
# observations remain unchanged. The official model always uses all eligible rows.
# 4/n is a screening heuristic, not a definition of bad data.
fit_sensitivity <- function(x,case) {
  keep <- seq_len(nrow(x)); initial <- length(keep)
  rounds <- if(case=='Cook_4n_3_rounds') 3L else 1L
  for(step in seq_len(rounds)) {
    f <- lm(MODEL_FORMULA,data=x[keep,,drop=FALSE],na.action=na.fail)
    n <- length(keep); p <- f$rank; cd <- cooks.distance(f)
    flag <- switch(case,All=rep(FALSE,n),Cook_4n=cd>4/n,
      Cook_4np=cd>4/(n-p),Cook_4n_3_rounds=cd>4/n,Cook_1=cd>1,
      Studentized_3=abs(rstudent(f))>3,Leverage_3pn=hatvalues(f)>3*p/n,
      stop('Unknown sensitivity case'))
    next_keep <- keep[!(flag %in% TRUE)]
    if(length(next_keep)<3L || length(next_keep)<.8*initial) stop('Sensitivity removal exceeds 20% cap or insufficient rows')
    if(identical(next_keep,keep)) break
    keep <- next_keep
  }
  list(fit=lm(MODEL_FORMULA,data=x[keep,,drop=FALSE],na.action=na.fail),
       removed=initial-length(keep))
}
cases <- c('All','Cook_4n','Cook_4np','Cook_4n_3_rounds','Cook_1','Studentized_3','Leverage_3pn')
sensitivity <- do.call(rbind,lapply(cases,function(case) {
  tryCatch({
    a <- fit_sensitivity(train,case); s <- score(valid$tip_amount,predict(a$fit,valid))
    cbind(Case=case,Removed=a$removed,Removed_Pct=100*a$removed/nrow(train),
      Intercept=unname(coef(a$fit)[1]),Slope=unname(coef(a$fit)[2]),s,Error='')
  },error=function(e) {
    s <- score(valid$tip_amount,predict(model,valid)); s[1,] <- NA
    cbind(Case=case,Removed=NA_integer_,Removed_Pct=NA_real_,Intercept=NA_real_,Slope=NA_real_,s,Error=conditionMessage(e))
  })
}))
sensitivity$Delta_RMSE <- sensitivity$RMSE-sensitivity$RMSE[sensitivity$Case=='All']
cd <- cooks.distance(model); h <- hatvalues(model); rs <- rstudent(model)
j <- head(order(cd,decreasing=TRUE,na.last=NA),100L)
influence <- data.frame(ID=train$.id[j],Actual=train$tip_amount[j],Fare=train$pre_tip_amount[j],
  Predicted=fitted(model)[j],Residual=residuals(model)[j],Studentized=rs[j],Leverage=h[j],Cook_D=cd[j])

# 07. Repeated five-fold cross-validation --------------------------------
# Fixed scope and formula; conditional on earlier exploratory selection.
# Monthly stratification keeps all seasons represented. Pool OOF errors rather
# than averaging fold RMSE. No validation or test records enter these fits.
set.seed(SEED+500L)
fold_list <- lapply(seq_len(REPEATS),function(r) {
  f <- integer(nrow(train))
  for(i in split(seq_len(nrow(train)),train$pickup_month)) f[i] <- sample(rep(seq_len(K),length.out=length(i)))
  f
})
fold_results <- pooled <- list()
for(r in seq_len(REPEATS)) {
  fold <- fold_list[[r]]; pred <- mean_pred <- rep(NA_real_,nrow(train))
  for(k in seq_len(K)) {
    i <- which(fold!=k); j <- which(fold==k)
    f <- lm(MODEL_FORMULA,data=train[i,],na.action=na.fail)
    pred[j] <- predict(f,train[j,]); mean_pred[j] <- mean(train$tip_amount[i])
    fold_results[[length(fold_results)+1L]] <- cbind(Repeat=r,Fold=k,score(train$tip_amount[j],pred[j]))
  }
  pooled[[r]] <- rbind(cbind(Repeat=r,Model='OLS',score(train$tip_amount,pred)),
    cbind(Repeat=r,Model='Mean-only benchmark',score(train$tip_amount,mean_pred)))
}
cv_folds <- do.call(rbind,fold_results); cv_pooled <- do.call(rbind,pooled)
cv_summary <- do.call(rbind,lapply(split(cv_pooled,cv_pooled$Model),function(x) {
  rmse <- sqrt(mean(x$MSPE)); mae <- mean(x$MAE)
  data.frame(Model=x$Model[1],RMSE=rmse,MAE=mae,Both_PASS=rmse<=RMSE_TARGET & mae<=MAE_TARGET)
}))

# 08. Final refit and optional genuinely new holdout ----------------------
# Existing Validation was inspected in earlier project development, so its
# score is not an independent test. Refit the fixed model on Train+Validation.
development <- rbind(train,valid)
final_model <- lm(tip_amount ~ pre_tip_amount,data=development,na.action=na.fail)
performance <- rbind(performance,evaluate(final_model,development,'Development refit (in sample)'))
final_diag <- diagnostics(final_model)
holdout_status <- 'No new independent holdout supplied; final test performance not established.'
if(nzchar(NEW_HOLDOUT)) {
  stopifnot(nzchar(HOLDOUT_PROVENANCE),file.exists(NEW_HOLDOUT))
  if(grepl('sealed_test',basename(NEW_HOLDOUT),ignore.case=TRUE)) stop('Do not reuse the old Test')
  new_all <- readRDS(NEW_HOLDOUT); check_data(new_all); verify_fare(new_all)
  # Check exact source-record overlap against known Train and Validation.
  # This cannot prove independence from other historical samples: provenance is required.
  fields <- c('VendorID','tpep_pickup_datetime','tpep_dropoff_datetime','passenger_count','trip_distance',
    'RatecodeID','store_and_fwd_flag','PULocationID','DOLocationID','payment_type','fare_amount','extra',
    'mta_tax','tip_amount','tolls_amount','improvement_surcharge','total_amount','congestion_surcharge','Airport_fee')
  key <- function(x) {
    stopifnot(all(fields %in% names(x)))
    vals <- lapply(x[fields],function(v) if(inherits(v,'POSIXt')) format(v,tz='UTC',format='%Y-%m-%d %H:%M:%OS6') else if(is.numeric(v)) sprintf('%.17g',v) else as.character(v))
    do.call(paste,c(vals,sep='|'))
  }
  nk <- key(new_all); stopifnot(!anyDuplicated(nk),!any(nk %in% c(key(train_all),key(valid_all))))
  new <- focus(new_all); stopifnot(nrow(new)>0,all(1:12 %in% new$pickup_month))
  lock <- file.path(OUTPUT_DIR,'NEW_HOLDOUT_EVALUATED.txt')
  if(file.exists(lock)) stop('New holdout already evaluated; use the saved results, not further tuning.')
  writeLines(c(as.character(Sys.time()),HOLDOUT_PROVENANCE,unname(tools::md5sum(NEW_HOLDOUT))),lock)
  performance <- rbind(performance,evaluate(final_model,new,'New holdout'))
  population <- rbind(population,coverage(new_all,new,'New holdout'))
  holdout_status <- paste('New holdout evaluated; provenance supplied by analyst:',HOLDOUT_PROVENANCE)
}
saveRDS(final_model,file.path(OUTPUT_DIR,'final_model.rds'))
saveRDS(list(formula=MODEL_FORMULA,fare_limit=FARE_LIMIT,estimator='OLS',model=final_model),
  file.path(OUTPUT_DIR,'model_specification.rds'))

# 09. Diagnostic visualizations -----------------------------------------
# Display limits apply only to the scatterplot; no records are removed from fits.
set.seed(SEED+91L); j <- sample.int(nrow(train),min(5000L,nrow(train)))
png(file.path(OUTPUT_DIR,'Regression_Diagnostics.png'),width=1500,height=1100,res=150)
par(mfrow=c(2,2),mar=c(4,4,3,1))
plot(train$pre_tip_amount[j],train$tip_amount[j],pch=16,cex=.4,col=adjustcolor('steelblue',.35),
  xlab='Pre-tip fare (USD)',ylab='Tip (USD)',main='Fare and recorded tip'); abline(model,col='firebrick',lwd=2)
plot(fitted(model)[j],residuals(model)[j],pch=16,cex=.4,col=adjustcolor('steelblue',.35),
  xlab='Fitted tip (USD)',ylab='Residual (USD)',main='Residuals vs fitted'); abline(h=0,col='firebrick')
qqnorm(residuals(model)[j],pch=16,cex=.4,main='Normal Q-Q'); qqline(residuals(model)[j],col='firebrick')
plot(seq_along(cd),cd,type='h',col='steelblue',xlab='Training row',ylab='Cook distance',main='Influential observations'); abline(h=4/nrow(train),col='firebrick',lty=2)
dev.off()

# 10. Export a single workbook and console summary -----------------------
notes <- data.frame(Note=c(
 'Broad EDA covers all eligible standard-rate card transactions; prediction applies only to reconstructed pre-tip fares <= $20.',
 'Population and formula were selected during exploratory analysis; do not interpret focused-scope RMSE as whole-city RMSE.',
 'The pre-tip formula is an empirically reconciled provider-specific construction, not an official terminal tip-base specification.',
 'The official model uses all eligible focused records, with zero and unusually large valid tips retained.',
 'Unweighted RMSE and MAE are primary; monthly sampling-weighted results are supplemental.',
 'Repeated CV is conditional on prior selection, not nested CV. Existing Validation is previously inspected.',
 'Classical RESET and BP-style tests and sample Shapiro-Wilk are diagnostic; HC3 inference is exploratory after selection.',
 'Independence and causal effects are not established; there is only one predictor, so predictor multicollinearity is not applicable.',
 'Cook and other removal cases are training-only sensitivity checks; no evaluation observations are removed.',
 holdout_status))
# Report actual results only; no hard-coded validation or CV outcomes.
tables <- list('Data Cleansing'=list(Original_Summary=audit$summary_data,Cleansing=audit$cleansing,
  Focused_Population=population,Monthly_Coverage=monthly),
 'Candidate & Derived Variables'=list(Selection_Evidence=selection_evidence,Focused_Statistics=statistics,
  Associations=association,IQR_Flags=outlier_profile),
 'Selected Variable Combinations'=list(Specification=data.frame(Scope='FARE_LE20',Formula='tip_amount ~ pre_tip_amount',Estimator='OLS',Parameters=2),
  Train_Coefficients=coefficients_table(model),Train_HC3=robust_hc3(model),
  Final_Coefficients=coefficients_table(final_model),Final_HC3=robust_hc3(final_model)),
 'Validation'=list(Performance=performance,CV_Summary=cv_summary,CV_Pooled=cv_pooled,CV_Folds=cv_folds,
  Train_Diagnostics=train_diag,Final_Diagnostics=final_diag,Cook_Sensitivity=sensitivity,Influence=influence,Notes=notes))
wb <- openxlsx::createWorkbook()
header <- openxlsx::createStyle(fgFill='#17365D',fontColour='#FFFFFF',textDecoration='bold',wrapText=TRUE)
section <- openxlsx::createStyle(fgFill='#DCE6F1',fontColour='#17365D',textDecoration='bold')
for(sheet in names(tables)) {
  openxlsx::addWorksheet(wb,sheet,gridLines=FALSE); row <- 1L; maxcol <- 1L
  for(nm in names(tables[[sheet]])) {
    x <- as.data.frame(tables[[sheet]][[nm]]); if(!nrow(x)||!ncol(x)) next
    openxlsx::writeData(wb,sheet,nm,startRow=row,colNames=FALSE)
    openxlsx::addStyle(wb,sheet,section,rows=row,cols=1:max(1,ncol(x)),gridExpand=TRUE)
    openxlsx::writeData(wb,sheet,x,startRow=row+1L,headerStyle=header)
    for(k in seq_along(x)) if(is.numeric(x[[k]])) {
      fmt <- if(grepl('P_Value|_P$',names(x)[k])) '0.000E+00' else if(grepl('^(N|Raw|Eligible|Sample|Train|Validation|Test|Removed|Remaining|.*_N|Month|Step|Fold|Repeat|Parameters)$',names(x)[k])) '#,##0' else '0.000000'
      openxlsx::addStyle(wb,sheet,openxlsx::createStyle(numFmt=fmt),rows=seq.int(row+2L,row+1L+nrow(x)),cols=k,gridExpand=TRUE,stack=TRUE)
    }
    maxcol <- max(maxcol,ncol(x)); row <- row+nrow(x)+4L
  }
  openxlsx::setColWidths(wb,sheet,cols=seq_len(maxcol),widths=24)
  openxlsx::setColWidths(wb,sheet,cols=1,widths=40)
  openxlsx::freezePane(wb,sheet,firstRow=TRUE)
}
openxlsx::saveWorkbook(wb,file.path(OUTPUT_DIR,'DS6306_Final_Regression_Results.xlsx'),overwrite=TRUE)
saveRDS(tables,file.path(OUTPUT_DIR,'report_tables.rds'))
cat('\nPopulation coverage\n'); print(population,row.names=FALSE)
cat('\nPerformance\n'); print(performance,row.names=FALSE)
cat('\nRepeated CV\n'); print(cv_summary,row.names=FALSE)
cat('\nCook sensitivity (not used to select the final model)\n'); print(sensitivity,row.names=FALSE)
cat('\nFinal regression coefficients\n'); print(coefficients_table(final_model),row.names=FALSE)
cat('\n',holdout_status,'\n')
cat('Results saved to:',normalizePath(OUTPUT_DIR),'\n')
