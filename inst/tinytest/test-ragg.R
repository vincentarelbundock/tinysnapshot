source("helpers.R")

# 1st run: These tests fail 6 times and generate 3 reference plots
# 2nd run: These tests fail 3 times
library("tinytest")
using("tinysnapshot")
options(tinysnapshot_device = "ragg")

###### base R
p1 <- function() base_plot(mtcars$hp, mtcars$mpg)
p2 <- function() base_plot(mtcars$hp, mtcars$wt)

# good plot
# Run once to create the reference plot
# Run twice to pass the test
expect_snapshot_plot(p1, "ragg-base")

# bad plot always fails
if (
  Sys.info()["sysname"] %in%
    getOption("tinysnapshot_os", default = Sys.info()["sysname"])
) {
  expect_false(ignore(expect_snapshot_plot)(p2, "ragg-base", review = FALSE))
}

###### ggplot2
suppressPackageStartupMessages(library("ggplot2"))

p1 <- ggplot(mtcars, aes(mpg, hp)) +
  geom_point() +
  no_text()
expect_snapshot_plot(p1, "ragg-ggplot2_variable")

p2 <- ggplot(mtcars, aes(mpg, wt)) +
  geom_point() +
  no_text()
if (
  Sys.info()["sysname"] %in%
    getOption("tinysnapshot_os", default = Sys.info()["sysname"])
) {
  expect_false(ignore(expect_snapshot_plot)(
    p2,
    "ragg-ggplot2_variable",
    review = FALSE
  ))
}


options(tinysnapshot_device = NULL)
