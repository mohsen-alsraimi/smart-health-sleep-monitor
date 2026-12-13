# On-device implementation

mobile/lib/scoring.dart and local_store.dart implement the Python reference defaults below. The offline client uses compiled constants, independent of server environment variables. Compare the complete synthetic histories in mobile/test/fixtures/vectors.json after any scoring change. Increment algorithm version and migrate historical results when changing equations. No clinical validity is claimed.

# Experimental v1 • biomedical approval pending

These arbitrary engineering test functions exercise missing-data behavior. They have no diagnostic or clinical interpretation. Do not use for health decisions. No sleep-stage classifier is implemented.

Per UTC day discard packets below MIN_QUALITY (0.7). For each metric require valid values in MIN_HOURS distinct hourly bins (4). Calculate the sample-weighted mean x. Use max(0, 100 − |x − target| × slope). The following tuples give target, slope and default weight in config order.

* HEALTH_WEIGHTS uses resting HR (65,1.5,30), HRV (60,1,25), SpO2 (100,4,25), movement fraction (0.3,100,10), skin (34,10,10). Only movement=0 contributes to resting HR.
* SLEEP_WEIGHTS uses observed session continuity (weight 30), movement fraction (0,100,20), snoring fraction (0,100,25), SpO2 (100,4,25). Only explicitly marked samples contribute. Continuity is 100 × good occupied hours / inclusive marked hour span. It measures data continuity, not sleep efficiency. Multiple windows in a day share one span. Midnight splits sessions for scoring.

Divide the weighted sum by available weights only when their fraction is at least MIN_WEIGHT (0.6). Otherwise return null. Round to one decimal. For five hourly samples of resting HR 65, HRV 60, oxygen 99, skin 34, no movement or snoring and a marked session, expected results are 96 and 99. Period reports average scored days equally.

Change positive weights using comma-separated environment variables. Version any algorithm change and recompute existing materializations before comparing results. Scoring assumptions need BME review including biases from sparse samples, measurement timing and continuity.
