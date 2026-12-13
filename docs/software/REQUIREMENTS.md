# Team 4 traceability

Basis: Assignment 1, commented Team 4 proposal, Assignment 2 (Team04_Assignment2_Analysis.pdf, section 1), proposal.md, docs/mobile/PROPOSAL.md and idp-proto. Assignment 2 supersedes the early sensor list. The assignment originals were reviewed outside Git and are not redistributed here.

|ID|Acceptance criterion|Implementation and evidence still needed|
|---|---|---|
|R1|Resting HR MAE ≤5 BPM|hr, movement, paired reference CSV. Collect controlled resting readings.|
|R2|Resting SpO2 MAE ≤3 percentage points|spo2, paired reference CSV. Compare with reference oximeter.|
|R3|Movement/rest accuracy ≥90%|movement flag and labeled trials. Validate classifier on protocol trials.|
|R4|Stable skin temperature MAE ≤0.5 °C|skin and contact reference. Requires a skin sensor.|
|R5|100% of predefined score and PDF cases|mobile/test/local_test.dart checks Python history parity and nine PDF cases. Freeze test set and formula with BME and rerun for signoff.|
|R6|Controlled wireless PDR ≥99%|Frames, Receiver, committed local measurements and backend.validation. Run hardware sequence trial.|
|R7|Continuous operation ≥8 h|Timestamped packets can corroborate a timed battery trial. Measure elapsed operation independently.|
|R8|Total mass ≤60 g (should)|Weigh assembled watch with strap, enclosure and battery.|
|R9|Adjustable 140–220 mm (should)|Check closure and fit with wrist fixtures across range.|
|R10|Task completion ≥90%|Today, score components and Reports. Use approved usability study and count attempted tasks.|

R1–R7 and R10 are mandatory. A passing simulation does not establish hardware accuracy, battery life, usability or wireless performance.

Standalone acceptance requires first-run consent, direct subsequent access, optional system lock, encrypted restart recovery, source isolation, offline reports and local erasure. The release manifest excludes Internet. Validate the complete BLE path on a physical phone with cellular data and Wi-Fi disabled. No human collection is enabled.
