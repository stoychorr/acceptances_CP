SCALABILITY ANALYSIS PACKAGE

The workbook repairs the financial-source encoding before any ratio is calculated.

VALIDATION
Financial providers checked  311
Changed financial cells  895
Maximum tuition revenue share  1.000000
Tuition revenue shares above 100 percent  0
Negative tuition revenue shares  0
Maximum absolute income identity error  4.54747350886e-13
Maximum absolute expenditure identity error  5.68434188608e-14

PRIMARY SAMPLE
165 providers with financial year ending in 2024 and complete UCAS 2024 data.
115 providers have at least 5,000 main-scheme applicants.

DESCRIPTIVE RESULTS
All FY2024 providers, tuition share and offer rate  Pearson r = 0.168, p = 0.03127
Large providers, tuition share and offer rate  Pearson r = 0.486, p = 3.761e-08
Large providers, tuition share and applicant volume  Pearson r = -0.370, p = 4.688e-05

INTERPRETATION
The corrected data show a positive association between tuition dependence and offer rates among larger providers, together with a negative association between tuition dependence and applicant volume. This is consistent with a scalability mechanism, though it remains cross-sectional and non-causal.

RUNNING THE R SCRIPT
Place make_figures.R beside scalability_analysis.xlsx. Install readxl and ggplot2. Run Rscript make_figures.R. The script first stops if any tuition revenue share exceeds 100 percent.
