required_packages <- c("readxl", "ggplot2")

missing_packages <- required_packages[
  !vapply(required_packages, requireNamespace, logical(1), quietly = TRUE)
]

if (length(missing_packages) > 0) {
  stop(
    paste(
      "Install the following packages before running this script",
      paste(missing_packages, collapse = ", ")
    )
  )
}

library(readxl)
library(ggplot2)

input_file <- "scalability_analysis.xlsx"
output_dir <- "figures"

if (!file.exists(input_file)) {
  stop("Place this script in the same directory as scalability_analysis.xlsx")
}

if (!dir.exists(output_dir)) {
  dir.create(output_dir, recursive = TRUE)
}

data <- read_excel(input_file, sheet = "Analysis_2024")

required_columns <- c(
  "Financial Provider",
  "Tuition Revenue Share",
  "Main Scheme Applicants 2024",
  "UCAS Offer Rate 2024",
  "Accepted/Applicant Rate 2024"
)

missing_columns <- setdiff(required_columns, names(data))

if (length(missing_columns) > 0) {
  stop(
    paste(
      "Missing expected columns",
      paste(missing_columns, collapse = ", ")
    )
  )
}

data <- data[
  is.finite(data[["Tuition Revenue Share"]]) &
    is.finite(data[["Main Scheme Applicants 2024"]]) &
    is.finite(data[["UCAS Offer Rate 2024"]]),
]

large <- data[data[["Main Scheme Applicants 2024"]] >= 5000, ]

if (any(data[["Tuition Revenue Share"]] > 1, na.rm = TRUE)) {
  stop("Validation failed. Tuition revenue share exceeds 100 percent.")
}

if (any(data[["Tuition Revenue Share"]] < 0, na.rm = TRUE)) {
  stop("Validation failed. Tuition revenue share is negative.")
}

percent_labels <- function(x) {
  paste0(round(100 * x), "%")
}

make_regression_label <- function(model, digits = 3) {
  coefficients <- coef(model)
  intercept <- unname(coefficients[1])
  slope <- unname(coefficients[2])
  r_squared <- summary(model)$r.squared
  n_obs <- nobs(model)

  slope_sign <- ifelse(slope >= 0, "+", "-")

  paste0(
    "y = ",
    formatC(intercept, format = "f", digits = digits),
    " ",
    slope_sign,
    " ",
    formatC(abs(slope), format = "f", digits = digits),
    "x",
    "\nR² = ",
    formatC(r_squared, format = "f", digits = digits),
    "   N = ",
    n_obs
  )
}

make_scatterplot <- function(
  df,
  x_column,
  y_column,
  title,
  subtitle = NULL,
  x_label,
  y_label,
  filename,
  point_size_column = NULL,
  x_percent = FALSE,
  y_percent = FALSE,
  y_log = FALSE,
  caption = NULL
) {
  plot_data <- df[
    is.finite(df[[x_column]]) &
      is.finite(df[[y_column]]),
  ]

  model <- lm(plot_data[[y_column]] ~ plot_data[[x_column]])
  annotation <- make_regression_label(model)

  x_position <- min(plot_data[[x_column]], na.rm = TRUE)
  y_position <- max(plot_data[[y_column]], na.rm = TRUE)

  if (is.null(point_size_column)) {
    plot <- ggplot(
      plot_data,
      aes(
        x = .data[[x_column]],
        y = .data[[y_column]]
      )
    ) +
      geom_point(alpha = 0.60)
  } else {
    plot <- ggplot(
      plot_data,
      aes(
        x = .data[[x_column]],
        y = .data[[y_column]],
        size = .data[[point_size_column]]
      )
    ) +
      geom_point(alpha = 0.55)
  }

  plot <- plot +
    geom_smooth(
      method = "lm",
      formula = y ~ x,
      se = TRUE
    ) +
    annotate(
      "label",
      x = x_position,
      y = y_position,
      label = annotation,
      hjust = 0,
      vjust = 1,
      size = 4.2,
      label.size = 0.25
    ) +
    labs(
      title = title,
      subtitle = subtitle,
      x = x_label,
      y = y_label,
      size = if (!is.null(point_size_column)) "Applicants" else NULL,
      caption = caption
    ) +
    theme_minimal(base_size = 12) +
    theme(
      plot.title = element_text(face = "bold"),
      plot.subtitle = element_text(),
      plot.caption = element_text(hjust = 0)
    )

  if (x_percent) {
    plot <- plot +
      scale_x_continuous(
        labels = percent_labels,
        limits = c(0, 1.02)
      )
  }

  if (y_percent) {
    plot <- plot +
      scale_y_continuous(
        labels = percent_labels,
        limits = c(0, 1.02)
      )
  }

  if (y_log) {
    plot <- plot + scale_y_log10()
  }

  ggsave(
    filename = file.path(output_dir, filename),
    plot = plot,
    width = 9,
    height = 6,
    dpi = 300
  )

  model_output <- data.frame(
    Figure = filename,
    N = nobs(model),
    Intercept = unname(coef(model)[1]),
    Slope = unname(coef(model)[2]),
    R_squared = summary(model)$r.squared,
    Adjusted_R_squared = summary(model)$adj.r.squared,
    Slope_SE = summary(model)$coefficients[2, 2],
    Slope_t = summary(model)$coefficients[2, 3],
    Slope_p = summary(model)$coefficients[2, 4],
    check.names = FALSE
  )

  return(model_output)
}

results <- rbind(
  make_scatterplot(
    df = data,
    x_column = "Tuition Revenue Share",
    y_column = "UCAS Offer Rate 2024",
    title = "Tuition dependence and offer rates, FY2024 providers",
    x_label = "Tuition revenue share",
    y_label = "UCAS main-scheme offer rate",
    filename = "01_offer_rate_all_providers.png",
    point_size_column = "Main Scheme Applicants 2024",
    x_percent = TRUE,
    y_percent = TRUE,
    caption = "Cross-sectional association using providers whose financial year ends in 2024."
  ),
  make_scatterplot(
    df = large,
    x_column = "Tuition Revenue Share",
    y_column = "UCAS Offer Rate 2024",
    title = "Tuition dependence and offer rates among large providers",
    subtitle = "Providers with at least 5,000 main-scheme applicants",
    x_label = "Tuition revenue share",
    y_label = "UCAS main-scheme offer rate",
    filename = "02_offer_rate_large_providers.png",
    point_size_column = "Main Scheme Applicants 2024",
    x_percent = TRUE,
    y_percent = TRUE,
    caption = "The 5,000-applicant threshold defines a descriptive subsample."
  ),
  make_scatterplot(
    df = large,
    x_column = "Tuition Revenue Share",
    y_column = "Main Scheme Applicants 2024",
    title = "Tuition dependence and applicant scale",
    subtitle = "Providers with at least 5,000 main-scheme applicants",
    x_label = "Tuition revenue share",
    y_label = "Main-scheme applicants, log scale",
    filename = "03_applicant_scale_large_providers.png",
    x_percent = TRUE,
    y_log = TRUE,
    caption = "The regression is estimated in levels even though the y-axis is displayed on a log scale."
  ),
  make_scatterplot(
    df = large,
    x_column = "Tuition Revenue Share",
    y_column = "Accepted/Applicant Rate 2024",
    title = "Tuition dependence and accepted-applicant conversion",
    subtitle = "Providers with at least 5,000 main-scheme applicants",
    x_label = "Tuition revenue share",
    y_label = "Accepted applicants divided by applicants",
    filename = "04_accepted_applicant_rate_large_providers.png",
    x_percent = TRUE,
    y_percent = TRUE,
    caption = "This ratio also reflects applicant choice and is not a pure selectivity measure."
  )
)

write.csv(
  results,
  file = "regression_results_from_R.csv",
  row.names = FALSE
)

print(results)
message("Validation passed. Figures and regression_results_from_R.csv were created.")
