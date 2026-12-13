# NYC Yellow Taxi tips, 2024: Yongjoon's findings (YJ)

Generated on 2026-12-06 from all 12 months of 2024, credit card trips only (cash tips are not recorded). YJ analysis of 240,000 trips in its train and validation partitions, weighted to monthly volume.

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

## YJ prediction model

- Scope: trips with a pre-tip fare of $20 or less (61% of weighted trips).
- Model: predicted tip = $0.31 + 0.159 x pre-tip fare.
- Validation: RMSE 1.102, MAE 0.711. Repeated 5-fold CV RMSE 1.263.
- The $20 scope was chosen during exploration and no independent holdout exists yet.
