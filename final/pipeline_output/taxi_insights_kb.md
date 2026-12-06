# NYC Yellow Taxi tips, 2024: findings

Generated on 2026-12-06 from all 12 months of 2024, credit card trips only (cash tips are not recorded). Two analyses: Part 1 (200,004 trips, equal per month) and YJ (240,000 trips in its train and validation partitions, weighted to monthly volume).

## Airport vs non-airport tipping

- Non-airport: mean tip $3.67, mean tip rate 25.1% (183,686 trips).
- Airport (JFK, LaGuardia): mean tip $11.59, mean tip rate 21.3% (16,318 trips).
- Airport trips tip more dollars and a smaller share of the fare.
- Tip rate here is the average of each trip's tip divided by its fare.

## Trip distance and tipping

- 0-1 miles: mean tip $2.30, mean tip rate 30.6%.
- 1-2 miles: mean tip $3.00, mean tip rate 25.4%.
- 2-5 miles: mean tip $4.23, mean tip rate 22.0%.
- 5-10 miles: mean tip $7.41, mean tip rate 20.7%.
- 10-20 miles: mean tip $11.93, mean tip rate 19.2%.
- 20+ miles: mean tip $14.81, mean tip rate 17.5%.
- From the shortest to the longest trips, the mean tip rises and the tip rate falls.

## Fare level and tipping (YJ, weighted)

- Pre-tip fare <= $10: mean tip $1.82, weighted tip rate 34.5%, zero tips 5.2%.
- Pre-tip fare $10-20: mean tip $2.71, weighted tip rate 26.4%, zero tips 3.8%.
- Pre-tip fare $20-30: mean tip $4.24, weighted tip rate 22.2%, zero tips 3.9%.
- Pre-tip fare $30-50: mean tip $6.45, weighted tip rate 20.7%, zero tips 4.7%.
- Pre-tip fare $50-75: mean tip $10.67, weighted tip rate 22.7%, zero tips 4.7%.
- Pre-tip fare > $75: mean tip $14.12, weighted tip rate 18.8%, zero tips 7.1%.

## Time of day and zero tips (YJ, weighted)

- Weekday, Late night (0-5): zero-tip share 7.0%, mean tip $4.06.
- Weekday, Morning (6-9): zero-tip share 3.3%, mean tip $3.60.
- Weekday, Midday (10-15): zero-tip share 3.2%, mean tip $4.12.
- Weekday, Evening (16-19): zero-tip share 3.5%, mean tip $4.12.
- Weekday, Night (20-23): zero-tip share 3.8%, mean tip $4.00.
- Weekend, Late night (0-5): zero-tip share 8.4%, mean tip $3.38.
- Weekend, Morning (6-9): zero-tip share 4.6%, mean tip $3.69.
- Weekend, Midday (10-15): zero-tip share 4.1%, mean tip $3.76.
- Weekend, Evening (16-19): zero-tip share 4.7%, mean tip $3.80.
- Weekend, Night (20-23): zero-tip share 4.9%, mean tip $3.90.
- A recorded zero does not rule out a cash tip.

## Part 1 prediction model

- Scope: non-airport pickups only. Airport trips are excluded. Training tips capped at $25; predictions below zero set to zero.
- Inputs: log distance (quadratic), pickup hour, pickup borough, passenger count, trip duration, pre-tip total.
- Held-out test: RMSE 1.962, MAE 1.141. Course targets (RMSE <= 2, MAE <= 1.5) met.
- Over ten random 80/20 splits, RMSE ranged from 1.906 to 1.984.
- Model steps were compared on the test split, so the test score is slightly optimistic.
- Diagnostics: Shapiro-Wilk (5,000 residuals) rejected; Breusch-Pagan rejected; Ramsey RESET rejected. Coefficient p-values use robust (HC3) standard errors.
- Diagnostics use a refit on 40,000 training trips (to fit in memory). Cook's distance: removing 2,318 influential trips moves test RMSE from 1.963 to 1.994.

## YJ prediction model

- Scope: trips with a pre-tip fare of $20 or less (61% of weighted trips).
- Model: predicted tip = $0.31 + 0.159 x pre-tip fare.
- Validation: RMSE 1.102, MAE 0.711. Repeated 5-fold CV RMSE 1.263.
- The $20 scope was chosen during exploration and no independent holdout exists yet.

## Comparing the two models

- Do not compare Part 1's and YJ's RMSE. They cover different trips (YJ only fares of $20 or less) and different splits.
