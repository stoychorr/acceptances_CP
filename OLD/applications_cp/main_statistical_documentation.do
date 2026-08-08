/****************************************************************************************
 BREXIT UCAS: ADMISSIONS-PIPELINE CONDUCT MODELS ONLY
 Clean Stata pipeline
 Author: Stoycho Rusinov
****************************************************************************************/

clear all
set more off
version 18


/****************************************************************************************
 0. PACKAGE CHECKS
****************************************************************************************/

cap which ftools
if _rc ssc install ftools, replace

cap which reghdfe
if _rc ssc install reghdfe, replace

cap which xtqreg
if _rc ssc install xtqreg, replace

cap which esttab
if _rc ssc install estout, replace

cap which parmest
if _rc ssc install parmest, replace

cap which coefplot
if _rc ssc install coefplot, replace

cap which xtabond2
if _rc ssc install xtabond2, replace


/****************************************************************************************
 1. GLOBAL PATHS
****************************************************************************************/

global datafile "C:\Users\Stoycho.rusinov\Documents\GitHub\acceptances_CP\applications_cp\data_filtered.xlsx"
global sheetname "full_data"


/****************************************************************************************
 2. REUSABLE GROUP-DEFINITION PROGRAM
****************************************************************************************/

capture program drop define_ucas_groups

program define define_ucas_groups

    capture drop eu_real
    capture drop synth_standard
    capture drop synth_poor
    capture drop synth_rich

    /*
        Treatment group:
        EU fee-shock countries.

        Ireland is deliberately NOT coded as treated here.
        In this design, Ireland is retained as part of the standard synthetic-control pool.
    */

    gen byte eu_real = 0

    replace eu_real = 1 if ///
        inlist(Domicile_named_country, "Austria", "Belgium", "Bulgaria", "Croatia", "Cyprus (European Union)") | ///
        inlist(Domicile_named_country, "Czech Republic", "Denmark", "Estonia", "Finland", "France") | ///
        inlist(Domicile_named_country, "Germany", "Greece", "Hungary", "Italy", "Latvia") | ///
        inlist(Domicile_named_country, "Lithuania", "Luxembourg", "Malta", "Netherlands", "Poland") | ///
        inlist(Domicile_named_country, "Portugal", "Romania", "Slovakia", "Slovenia", "Spain", "Sweden")


    /*
        Standard synthetic-control donor pool.
        Ireland is included here.
    */

    gen byte synth_standard = 0

    replace synth_standard = 1 if ///
        inlist(Domicile_named_country, "Australia", "Saudi Arabia", "Russian Federation", "Peru", "Kuwait") | ///
        inlist(Domicile_named_country, "Bahrain", "Singapore", "Switzerland", "Hong Kong", "United States of America") | ///
        inlist(Domicile_named_country, "Thailand", "Canada", "Mauritius", "Qatar", "Norway") | ///
        inlist(Domicile_named_country, "Israel", "Malaysia", "Jordan", "Albania", "Serbia") | ///
        inlist(Domicile_named_country, "Ireland", "Jersey", "Macao", "United Arab Emirates", "Vietnam [Viet Nam]") | ///
        Domicile_named_country == "Turkey"


    /*
        Alternative poor donor pool.
    */

    gen byte synth_poor = 0

    replace synth_poor = 1 if ///
        inlist(Domicile_named_country, "Pakistan", "Nepal", "Bangladesh", "Ethiopia") | ///
        inlist(Domicile_named_country, "Uganda", "Tanzania, United Republic of", "Rwanda", "Mozambique") | ///
        inlist(Domicile_named_country, "Malawi", "Sierra Leone", "Ghana", "Nigeria") | ///
        inlist(Domicile_named_country, "Kenya", "Zimbabwe")


    /*
        Alternative rich donor pool.
    */

    gen byte synth_rich = 0

    replace synth_rich = 1 if ///
        inlist(Domicile_named_country, "United States of America", "Canada", "Australia", "Norway") | ///
        inlist(Domicile_named_country, "Switzerland", "Singapore", "Qatar", "United Arab Emirates") | ///
        inlist(Domicile_named_country, "Kuwait", "Saudi Arabia", "Israel", "Japan") | ///
        Domicile_named_country == "Hong Kong"


    /*
        Safety checks:
        no country should be both treated and synthetic control.
    */

    count if eu_real == 1 & synth_standard == 1
    assert r(N) == 0

    count if eu_real == 1 & synth_poor == 1
    assert r(N) == 0

    count if eu_real == 1 & synth_rich == 1
    assert r(N) == 0

end


/****************************************************************************************
 3. REUSABLE IMPORT AND BASIC CLEANING PROGRAM
****************************************************************************************/

capture program drop import_ucas_clean

program define import_ucas_clean

    import excel "$datafile", sheet("$sheetname") firstrow clear

    keep if Year >= 2016
    drop if Domicile_named_country == "All"

    destring Acceptance_rate, replace ignore(",") force
    destring Applicants, replace ignore(",") force
    destring Accepted_applicants, replace ignore(",") force

    define_ucas_groups

end


/****************************************************************************************
 4. MAIN STANDARD SYNTHETIC-CONTROL SAMPLE
****************************************************************************************/

import_ucas_clean

keep if eu_real == 1 | synth_standard == 1

encode Domicile_named_country, gen(country_id)

isid country_id Year
xtset country_id Year


/****************************************************************************************
 5. MAIN VARIABLES
****************************************************************************************/

gen byte post = Year >= 2021

gen event_time = Year - 2020
gen event_id   = event_time + 10

gen acc_rate    = Acceptance_rate
gen ln_acc_rate = ln(acc_rate)
gen ln_app_lag  = ln(L.Applicants)

drop if missing(ln_acc_rate, ln_app_lag, eu_real, post, event_time)

summarize Year Applicants Accepted_applicants acc_rate ln_acc_rate ln_app_lag post country_id

tab Domicile_named_country if eu_real == 1
tab Domicile_named_country if synth_standard == 1


/****************************************************************************************
 6. STATIC ADMISSIONS-PIPELINE CONDUCT MODEL
****************************************************************************************/

eststo clear

reghdfe ln_acc_rate ///
    c.ln_app_lag ///
    i.eu_real#c.ln_app_lag ///
    i.post#c.ln_app_lag ///
    i.eu_real#i.post#c.ln_app_lag, ///
    absorb(country_id Year) ///
    vce(cluster country_id)

eststo conduct_static_hdfe


/*
    Dummy-equivalent version for checking equivalence with reghdfe.
*/

reg ln_acc_rate ///
    c.ln_app_lag ///
    i.eu_real#c.ln_app_lag ///
    i.post#c.ln_app_lag ///
    i.eu_real#i.post#c.ln_app_lag ///
    i.country_id i.Year, ///
    vce(cluster country_id)

eststo conduct_static_reg

/****************************************************************************************
SCALABILITY SPEC:

ln_acc_rate_it =
    country FE
  + year FE
  + beta1 * ln_app_lag_it
  + beta2 * (EU_i x Post_t)
  + beta3 * (EU_i x Post_t x ln_app_lag_it)
  + error_it

beta2 = EU post-Brexit level / cost shift
beta3 = EU post-Brexit scalability / pipeline-conduct shift

If beta2 < 0:
    EU acceptance rates shifted down after Brexit.

If beta3 < 0:
    EU applicant pipelines became less scalable after Brexit.
****************************************************************************************/
gen eu_post = eu_real * post
gen eu_post_lagapp = eu_real * post * ln_app_lag

reghdfe ln_acc_rate ///
    c.ln_app_lag ///
    eu_post ///
    eu_post_lagapp, ///
    absorb(country_id Year) ///
    vce(cluster country_id)
	
/****************************************************************************************
SCALABILITY MODEL:
SEPARATE 2021 SHOCK AND 2022+ PERSISTENCE
PORTUGAL REMOVED
****************************************************************************************/

capture drop post_2021 post_2022plus
capture drop eu_post_2021 eu_post_2022plus
capture drop eu_post_2021_lagapp eu_post_2022plus_lagapp

gen byte post_2021     = Year == 2021
gen byte post_2022plus = Year >= 2022

gen eu_post_2021     = eu_real * post_2021
gen eu_post_2022plus = eu_real * post_2022plus

gen eu_post_2021_lagapp     = eu_real * post_2021 * ln_app_lag
gen eu_post_2022plus_lagapp = eu_real * post_2022plus * ln_app_lag

reghdfe ln_acc_rate ///
    eu_post_2021_lagapp ///
    eu_post_2022plus_lagapp ///
    if Domicile_named_country != "Portugal", ///
    absorb(country_id Year) ///
    vce(cluster country_id)

estimates store split_post

coefplot split_post, ///
    keep(eu_post_2021_lagapp eu_post_2022plus_lagapp) ///
    vertical ///
    yline(0, lpattern(dash)) ///
    ciopts(recast(rcap)) ///
    rename( ///
        eu_post_2021_lagapp = "EU × 2021 × log Applicants" ///
        eu_post_2022plus_lagapp = "EU × 2022+ × log Applicants" ///
    ) ///
    title("Brexit admissions-pipeline conduct effect") ///
    ytitle("Coefficient on lagged applicant pipeline") ///
    xtitle("") ///
    scheme(s1color)

/****************************************************************************************
INTERPRETATION:
    Removing Portugal and splitting the post-Brexit period shows that the strongest
    EU-specific effect is concentrated in 2021 as a level/cost-channel shock.

    eu_post_2021 = -0.384, p < 0.01
        => large downward shift in EU acceptance rates in 2021.

    eu_post_2021_lagapp and eu_post_2022plus_lagapp are not statistically significant.
        => weaker evidence that the pipeline-slope/scalability channel survives this
           split-period specification.

    Interpretation:
        Brexit initially reduced EU admissions through a discrete cost/yield uncertainty
        shock. Persistent scalability effects are not strongly identified in this
        specification.
****************************************************************************************/

/****************************************************************************************
 7. EVENT-STUDY ADMISSIONS-PIPELINE CONDUCT MODEL
****************************************************************************************/

reghdfe ln_acc_rate ///
    c.ln_app_lag ///
    i.eu_real#c.ln_app_lag ///
    ib10.event_id#c.ln_app_lag ///
    i.eu_real#ib10.event_id#c.ln_app_lag, ///
    absorb(country_id Year) ///
    vce(cluster country_id)

eststo conduct_event


coefplot conduct_event, ///
    keep(1.eu_real#*.event_id#c.ln_app_lag) ///
    vertical ///
    yline(0) ///
    omitted ///
    coeflabels( ///
        1.eu_real#6.event_id#c.ln_app_lag  = "-4" ///
        1.eu_real#7.event_id#c.ln_app_lag  = "-3" ///
        1.eu_real#8.event_id#c.ln_app_lag  = "-2" ///
        1.eu_real#9.event_id#c.ln_app_lag  = "-1" ///
        1.eu_real#10.event_id#c.ln_app_lag = "0" ///
        1.eu_real#11.event_id#c.ln_app_lag = "1" ///
        1.eu_real#12.event_id#c.ln_app_lag = "2" ///
        1.eu_real#13.event_id#c.ln_app_lag = "3" ///
        1.eu_real#14.event_id#c.ln_app_lag = "4" ///
        1.eu_real#15.event_id#c.ln_app_lag = "5" ///
    ) ///
    title("Dynamic admissions-pipeline conduct parameter") ///
    xtitle("Years relative to 2020") ///
    ytitle("EU x year x lagged applicant elasticity")

graph export "conduct_event_study.png", replace


/****************************************************************************************
 8. QUANTILE ADMISSIONS-PIPELINE CONDUCT MODELS
****************************************************************************************/

/*
    xtqreg handles country fixed effects through the panel quantile estimator.
    Year fixed effects are included manually with i.Year.
*/

xtqreg ln_acc_rate ///
    c.ln_app_lag ///
    i.eu_real#c.ln_app_lag ///
    i.post#c.ln_app_lag ///
    i.eu_real#i.post#c.ln_app_lag ///
    i.Year, ///
    quantile(.25)

eststo conduct_q25


xtqreg ln_acc_rate ///
    c.ln_app_lag ///
    i.eu_real#c.ln_app_lag ///
    i.post#c.ln_app_lag ///
    i.eu_real#i.post#c.ln_app_lag ///
    i.Year, ///
    quantile(.50)

eststo conduct_q50


xtqreg ln_acc_rate ///
    c.ln_app_lag ///
    i.eu_real#c.ln_app_lag ///
    i.post#c.ln_app_lag ///
    i.eu_real#i.post#c.ln_app_lag ///
    i.Year, ///
    quantile(.75)

eststo conduct_q75


esttab conduct_q25 conduct_q50 conduct_q75, ///
    se ///
    star(* 0.10 ** 0.05 *** 0.01) ///
    title("MM-QR admissions-pipeline conduct models")


/****************************************************************************************
 9. DYNAMIC SYSTEM-GMM ADMISSIONS-PIPELINE CONDUCT MODEL
****************************************************************************************/

capture drop eu_lagapp post_lagapp eupost_lagapp

gen eu_lagapp     = eu_real * ln_app_lag
gen post_lagapp   = post * ln_app_lag
gen eupost_lagapp = eu_real * post * ln_app_lag

xtset country_id Year

xtabond2 ln_acc_rate ///
    L.ln_acc_rate ///
    ln_app_lag ///
    eu_lagapp ///
    post_lagapp ///
    eupost_lagapp ///
    i.Year, ///
    gmm(L.ln_acc_rate ln_app_lag eupost_lagapp, lag(2 .) collapse) ///
    iv(eu_lagapp post_lagapp i.Year, equation(level)) ///
    twostep robust small

eststo conduct_sysgmm

/****************************************************************************************
 10. SYSTEM-GMM ROBUSTNESS: NARROWER GMM LAG WINDOW
****************************************************************************************/

xtabond2 ln_acc_rate ///
    L.ln_acc_rate ///
    ln_app_lag ///
    eu_lagapp ///
    post_lagapp ///
    eupost_lagapp ///
    i.Year, ///
    gmm(L.ln_acc_rate ln_app_lag eupost_lagapp, lag(2 3) collapse) ///
    iv(eu_lagapp post_lagapp i.Year, equation(level)) ///
    twostep robust small

eststo conduct_sysgmm_lag23


/****************************************************************************************
 11. ALTERNATIVE CONTROL-GROUP MODELS
****************************************************************************************/

import_ucas_clean

/*
    Ireland is retained as part of the standard synthetic-control donor pool.
    It is not coded as treated EU.
*/

keep if eu_real == 1 | synth_poor == 1 | synth_rich == 1 | synth_standard == 1

encode Domicile_named_country, gen(country_id)

isid country_id Year
xtset country_id Year

gen byte post = Year >= 2021
gen event_time = Year - 2020

gen ln_acc_rate = ln(Acceptance_rate)
gen ln_app_lag  = ln(L.Applicants)

drop if missing(ln_acc_rate, ln_app_lag, eu_real, post)

summarize Year Applicants Accepted_applicants Acceptance_rate ln_acc_rate ln_app_lag post country_id

tab Domicile_named_country if eu_real == 1
tab Domicile_named_country if synth_poor == 1
tab Domicile_named_country if synth_rich == 1
tab Domicile_named_country if synth_standard == 1


/****************************************************************************************
 11.1 MODEL A: EU VS POOR CONTROLS
****************************************************************************************/

reghdfe ln_acc_rate ///
    c.ln_app_lag ///
    i.eu_real#c.ln_app_lag ///
    i.post#c.ln_app_lag ///
    i.eu_real#i.post#c.ln_app_lag ///
    if eu_real == 1 | synth_poor == 1, ///
    absorb(country_id Year) ///
    vce(cluster country_id)

eststo conduct_poor


/****************************************************************************************
 11.2 MODEL B: EU VS RICH CONTROLS
****************************************************************************************/

reghdfe ln_acc_rate ///
    c.ln_app_lag ///
    i.eu_real#c.ln_app_lag ///
    i.post#c.ln_app_lag ///
    i.eu_real#i.post#c.ln_app_lag ///
    if eu_real == 1 | synth_rich == 1, ///
    absorb(country_id Year) ///
    vce(cluster country_id)

eststo conduct_rich


/****************************************************************************************
 11.3 MODEL C: EU VS POOLED POOR + RICH CONTROLS
****************************************************************************************/

reghdfe ln_acc_rate ///
    c.ln_app_lag ///
    i.eu_real#c.ln_app_lag ///
    i.post#c.ln_app_lag ///
    i.eu_real#i.post#c.ln_app_lag ///
    if eu_real == 1 | synth_poor == 1 | synth_rich == 1, ///
    absorb(country_id Year) ///
    vce(cluster country_id)

eststo conduct_pooled


/****************************************************************************************
 11.4 MODEL D: EU VS STANDARD SYNTHETIC CONTROLS
****************************************************************************************/

reghdfe ln_acc_rate ///
    c.ln_app_lag ///
    i.eu_real#c.ln_app_lag ///
    i.post#c.ln_app_lag ///
    i.eu_real#i.post#c.ln_app_lag ///
    if eu_real == 1 | synth_standard == 1, ///
    absorb(country_id Year) ///
    vce(cluster country_id)

eststo conduct_standard


/****************************************************************************************
 11.5 MODEL E: EU MINUS PORTUGAL VS STANDARD SYNTHETIC CONTROLS
****************************************************************************************/

reghdfe ln_acc_rate ///
    c.ln_app_lag ///
    i.eu_real#c.ln_app_lag ///
    i.post#c.ln_app_lag ///
    i.eu_real#i.post#c.ln_app_lag ///
    if (eu_real == 1 | synth_standard == 1) ///
        & Domicile_named_country != "Portugal", ///
    absorb(country_id Year) ///
    vce(cluster country_id)

eststo c_std_nopt


/****************************************************************************************
 12. EXPORT CLEAN TABLES
****************************************************************************************/

esttab conduct_static_hdfe conduct_static_reg, ///
    se ///
    star(* 0.10 ** 0.05 *** 0.01) ///
    drop(*.country_id *.Year) ///
    title("Static admissions-pipeline conduct models")


esttab conduct_q25 conduct_q50 conduct_q75, ///
    se ///
    star(* 0.10 ** 0.05 *** 0.01) ///
    title("MM-QR admissions-pipeline conduct models")


esttab conduct_sysgmm conduct_sysgmm_lag23, ///
    se ///
    star(* 0.10 ** 0.05 *** 0.01) ///
    drop(*.Year) ///
    title("Dynamic system-GMM admissions-pipeline conduct models")


esttab conduct_poor conduct_rich conduct_pooled conduct_standard c_std_nopt, ///
    se ///
    star(* 0.10 ** 0.05 *** 0.01) ///
    title("Alternative donor-pool admissions-pipeline conduct models")


/****************************************************************************************
11.0.X EU VS POOLED POOR + RICH CONTROLS, SPLIT BY GROUP AND PERIOD
****************************************************************************************/

capture drop pooled_controls group_pool
gen byte pooled_controls = 0
replace pooled_controls = 1 if synth_poor == 1 | synth_rich == 1

gen byte group_pool = .
replace group_pool = 1 if eu_real == 1
replace group_pool = 2 if pooled_controls == 1
gen acc_rate=Acceptance_rate

label define group_pool_lbl 1 "EU countries" 2 "Pooled poor + rich controls", replace
label values group_pool group_pool_lbl

histogram acc_rate ///
    if eu_real == 1 | pooled_controls == 1, ///
    percent ///
    by(group_pool post, ///
        title("Acceptance-rate distributions: EU vs pooled poor + rich controls") ///
        note("Acceptance rate, country-year level. Pre = 2016-2020; Post = 2021-2025.") ///
    ) ///
    xtitle("Acceptance rate") ///
    ytitle("Percent") ///
    bin(25)

graph export "hist_acc_rate_eu_vs_pooled_controls_by_group_post.png", replace

