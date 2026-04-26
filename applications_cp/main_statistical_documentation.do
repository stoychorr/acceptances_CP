* BREXIT UCAS: ADMISSIONS-PIPELINE CONDUCT MODELS ONLY

clear all
set more off

cap which reghdfe
if _rc ssc install reghdfe, replace

cap which xtqreg
if _rc ssc install xtqreg, replace

cap which esttab
if _rc ssc install estout, replace

cap which parmest
if _rc ssc install parmest, replace

ssc install ftools, replace
ftools, compile

ssc install reghdfe, replace

ssc install require, replace

* Import

import excel "/Users/stoycho/Desktop/applications_cp/data_filtered.xlsx", sheet("full_data") firstrow clear

keep if Year >= 2016
drop if Domicile_named_country == "All"

gen sample = 0
gen eu_real = 0

replace eu_real = 1 if ///
    inlist(Domicile_named_country,"Austria","Belgium","Bulgaria","Croatia","Cyprus (European Union)") | ///
    inlist(Domicile_named_country,"Czech Republic","Denmark","Estonia","Finland","France") | ///
    inlist(Domicile_named_country,"Germany","Greece","Hungary","Italy","Latvia") | ///
    inlist(Domicile_named_country,"Lithuania","Luxembourg","Malta","Netherlands","Poland") | ///
    inlist(Domicile_named_country,"Portugal","Romania","Slovakia","Slovenia","Spain","Sweden")

replace sample = 1 if eu_real == 1

replace sample = 1 if ///
    inlist(Domicile_named_country,"Australia","Saudi Arabia","Russian Federation","Peru","Kuwait") | ///
    inlist(Domicile_named_country,"Bahrain","Singapore","Switzerland","Hong Kong","United States of America") | ///
    inlist(Domicile_named_country,"Thailand","Canada","Mauritius","Qatar","Norway") | ///
    inlist(Domicile_named_country,"Israel","Malaysia","Jordan","Albania","Serbia") | ///
    inlist(Domicile_named_country,"Ireland","Jersey","Macao","United Arab Emirates","Vietnam [Viet Nam]") | ///
    Domicile_named_country == "Turkey"

keep if sample == 1
drop sample

encode Domicile_named_country, gen(country_id)

duplicates report country_id Year
isid country_id Year
xtset country_id Year

*Variables
gen post = Year >= 2021
gen event_time = Year - 2020

capture confirm variable eu_real
if _rc {
    gen eu_real = .
    replace eu_real = 1 if inlist(Domicile_named_country, ///
        "Austria","Belgium","Bulgaria","Croatia","Cyprus","Czech Republic", ///
        "Denmark","Estonia","Finland","France","Germany","Greece","Hungary", ///
        "Ireland","Italy","Latvia","Lithuania","Luxembourg","Malta", ///
        "Netherlands","Poland","Portugal","Romania","Slovakia","Slovenia", ///
        "Spain","Sweden")
    replace eu_real = 0 if eu_real == .
}

gen acc_rate    = Acceptance_rate
destring acc_rate, replace ignore(",")
gen ln_acc_rate = ln(acc_rate + 1)
gen ln_app_lag  = ln(L.Applicants + 1)

drop if missing(ln_acc_rate, ln_app_lag, eu_real, post, event_time)

* STATIC PIPELINE CONDUCT PARAMETER

reghdfe ln_acc_rate ///
    c.ln_app_lag ///
    i.eu_real#c.ln_app_lag ///
    i.post#c.ln_app_lag ///
    i.eu_real#i.post#c.ln_app_lag, ///
    absorb(country_id Year) vce(cluster country_id)
	
	reg ln_acc_rate ///
    c.ln_app_lag ///
    i.eu_real#c.ln_app_lag ///
    i.post#c.ln_app_lag ///
    i.eu_real#i.post#c.ln_app_lag ///
    i.country_id i.Year, ///
    vce(cluster country_id)
	
* EVENT-STUDY PIPELINE CONDUCT MODEL

* Event-time variable
gen event_id = event_time + 10

* Dynamic conduct event-study model
reghdfe ln_acc_rate ///
    c.ln_app_lag ///
    i.eu_real#c.ln_app_lag ///
    ib10.event_id#c.ln_app_lag ///
    i.eu_real#ib10.event_id#c.ln_app_lag, ///
    absorb(country_id Year) vce(cluster country_id)

eststo conduct_event

* Plot only EU x event-time x lagged-applicant coefficients

cap which coefplot
if _rc ssc install coefplot, replace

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

* RELOAD DATA FOR QUANTILE MODELS

import excel "/Users/stoycho/Desktop/applications_cp/data_filtered.xlsx", ///
    sheet("full_data") firstrow clear

keep if Year >= 2016
drop if Domicile_named_country == "All"

* Keep exact EU + synthetic-control sample
gen sample = 0
gen eu_real = 0

replace eu_real = 1 if ///
    inlist(Domicile_named_country,"Austria","Belgium","Bulgaria","Croatia","Cyprus (European Union)") | ///
    inlist(Domicile_named_country,"Czech Republic","Denmark","Estonia","Finland","France") | ///
    inlist(Domicile_named_country,"Germany","Greece","Hungary","Italy","Latvia") | ///
    inlist(Domicile_named_country,"Lithuania","Luxembourg","Malta","Netherlands","Poland") | ///
    inlist(Domicile_named_country,"Portugal","Romania","Slovakia","Slovenia","Spain","Sweden")

replace sample = 1 if eu_real == 1

replace sample = 1 if ///
    inlist(Domicile_named_country,"Australia","Saudi Arabia","Russian Federation","Peru","Kuwait") | ///
    inlist(Domicile_named_country,"Bahrain","Singapore","Switzerland","Hong Kong","United States of America") | ///
    inlist(Domicile_named_country,"Thailand","Canada","Mauritius","Qatar","Norway") | ///
    inlist(Domicile_named_country,"Israel","Malaysia","Jordan","Albania","Serbia") | ///
    inlist(Domicile_named_country,"Ireland","Jersey","Macao","United Arab Emirates","Vietnam [Viet Nam]") | ///
    Domicile_named_country == "Turkey"

keep if sample == 1
drop sample

encode Domicile_named_country, gen(country_id)

destring Acceptance_rate, replace ignore(",") force

isid country_id Year
xtset country_id Year

gen post = Year >= 2021
gen event_time = Year - 2020

gen acc_rate    = Acceptance_rate
gen ln_acc_rate = ln(Acceptance_rate + 1)
gen ln_app_lag  = ln(L.Applicants + 1)

drop if missing(ln_acc_rate, ln_app_lag, eu_real, post)

* Quantile conduct event models
xtqreg ln_acc_rate ///
    c.ln_app_lag ///
    i.eu_real#c.ln_app_lag ///
    i.post#c.ln_app_lag ///
    i.eu_real#i.post#c.ln_app_lag ///
    i.Year, quantile(.25)

eststo conduct_q25

xtqreg ln_acc_rate ///
    c.ln_app_lag ///
    i.eu_real#c.ln_app_lag ///
    i.post#c.ln_app_lag ///
    i.eu_real#i.post#c.ln_app_lag ///
    i.Year, quantile(.50)

eststo conduct_q50

xtqreg ln_acc_rate ///
    c.ln_app_lag ///
    i.eu_real#c.ln_app_lag ///
    i.post#c.ln_app_lag ///
    i.eu_real#i.post#c.ln_app_lag ///
    i.Year, quantile(.75)

eststo conduct_q75

esttab conduct_q25 conduct_q50 conduct_q75, se

* REAL GMM: DYNAMIC ADMISSIONS-PIPELINE CONDUCT MODEL
* Same conduct structure as FE / quantile models


cap which xtabond2
if _rc ssc install xtabond2, replace

xtset country_id Year

* Same conduct interaction terms as the other models
capture drop eu_lagapp post_lagapp eupost_lagapp

gen eu_lagapp     = eu_real * ln_app_lag
gen post_lagapp   = post * ln_app_lag
gen eupost_lagapp = eu_real * post * ln_app_lag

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

* new regressions with alternative control groups

clear all
set more off

import excel "/Users/stoycho/Documents/GitHub/acceptances_CP/applications_cp/data_filtered.xlsx", ///
    sheet("full_data") firstrow clear

keep if Year >= 2016
drop if Domicile_named_country == "All"

destring Acceptance_rate, replace ignore(",") force
destring Applicants, replace ignore(",") force

* -------------------------
* Group definitions
* -------------------------

gen eu_real = inlist(Domicile_named_country,"Austria","Belgium","Bulgaria","Croatia","Cyprus (European Union)") | ///
              inlist(Domicile_named_country,"Czech Republic","Denmark","Estonia","Finland","France") | ///
              inlist(Domicile_named_country,"Germany","Greece","Hungary","Italy","Latvia") | ///
              inlist(Domicile_named_country,"Lithuania","Luxembourg","Malta","Netherlands","Poland") | ///
              inlist(Domicile_named_country,"Portugal","Romania","Slovakia","Slovenia","Spain","Sweden")

gen synth_poor = inlist(Domicile_named_country,"Pakistan","Nepal","Bangladesh","Ethiopia") | ///
                 inlist(Domicile_named_country,"Uganda","Tanzania, United Republic of","Rwanda","Mozambique") | ///
                 inlist(Domicile_named_country,"Malawi","Sierra Leone","Ghana","Nigeria") | ///
                 inlist(Domicile_named_country,"Kenya","Zimbabwe")

gen synth_rich = inlist(Domicile_named_country,"United States of America","Canada","Australia","Norway") | ///
                 inlist(Domicile_named_country,"Switzerland","Singapore","Qatar","United Arab Emirates") | ///
                 inlist(Domicile_named_country,"Kuwait","Saudi Arabia","Israel","Japan") | ///
                 Domicile_named_country == "Hong Kong"

gen synth_standard = ///
    inlist(Domicile_named_country,"Australia","Saudi Arabia","Russian Federation","Peru","Kuwait") | ///
    inlist(Domicile_named_country,"Bahrain","Singapore","Switzerland","Hong Kong","United States of America") | ///
    inlist(Domicile_named_country,"Thailand","Canada","Mauritius","Qatar","Norway") | ///
    inlist(Domicile_named_country,"Israel","Malaysia","Jordan","Albania","Serbia") | ///
    inlist(Domicile_named_country,"Ireland","Jersey","Macao","United Arab Emirates","Vietnam [Viet Nam]") | ///
    Domicile_named_country == "Turkey"

* Keep only countries ever used by the regression modules
keep if eu_real == 1 | synth_poor == 1 | synth_rich == 1 | synth_standard ==1

encode Domicile_named_country, gen(country_id)
isid country_id Year
xtset country_id Year

gen post = Year >= 2021
gen event_time = Year - 2020

gen ln_acc_rate = ln(Acceptance_rate + 1)
gen ln_app_lag  = ln(L.Applicants + 1)

drop if missing(ln_acc_rate, ln_app_lag, eu_real, post)

* Model 1: EU vs poor controls only

reghdfe ln_acc_rate ///
    c.ln_app_lag ///
    i.eu_real#c.ln_app_lag ///
    i.post#c.ln_app_lag ///
    i.eu_real#i.post#c.ln_app_lag ///
    if eu_real == 1 | synth_poor == 1, ///
    absorb(country_id Year) vce(cluster country_id)

eststo conduct_poor

* Model 2: EU vs rich controls only

reghdfe ln_acc_rate ///
    c.ln_app_lag ///
    i.eu_real#c.ln_app_lag ///
    i.post#c.ln_app_lag ///
    i.eu_real#i.post#c.ln_app_lag ///
    if eu_real == 1 | synth_rich == 1, ///
    absorb(country_id Year) vce(cluster country_id)

eststo conduct_rich

* Model 3: EU vs pooled poor + rich controls

reghdfe ln_acc_rate ///
    c.ln_app_lag ///
    i.eu_real#c.ln_app_lag ///
    i.post#c.ln_app_lag ///
    i.eu_real#i.post#c.ln_app_lag ///
    if eu_real == 1 | synth_poor == 1 | synth_rich == 1, ///
    absorb(country_id Year) vce(cluster country_id)

eststo conduct_pooled

* Model: EU minus Portugal vs standard synthetic controls

reghdfe ln_acc_rate ///
    c.ln_app_lag ///
    i.eu_real#c.ln_app_lag ///
    i.post#c.ln_app_lag ///
    i.eu_real#i.post#c.ln_app_lag ///
    if (eu_real == 1 | synth_standard == 1) ///
        & Domicile_named_country != "Portugal", ///
    absorb(country_id Year) vce(cluster country_id)

eststo c_std_nopt
