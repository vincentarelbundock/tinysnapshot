library(tinysnapshot)
local({
    root <- tempfile()
    tests <- file.path(root, "inst", "tinytest")
    dir.create(tests, recursive = TRUE)
    on.exit(unlink(root, recursive = TRUE))
    wd <- setwd(root)
    on.exit(setwd(wd), add = TRUE, after = FALSE)

    spread <- function(x) max(x) - min(x)
    alternative <- function(x) diff(range(x))
    path <- file.path(tests, "test-spread.R")
    writeLines(c("expect_equal(spread(1:3), 2)", "expect_equal(spread(c(-1, 3)), 4)"), path)
    same <- differential_functions(spread, alternative, jobs = 2)
    expect_equal(same$coverage$calls, c(2L, 2L))
    expect_true(all(same$results$same))
    expect_equal(nrow(same$differences), 0L)
    expect_equal(nrow(same$tests), 0L)
    expect_error(differential_functions(function(x) x, alternative), "named function as 'old'")
    expect_error(differential_functions(spread, alternative, tests = "missing.R"), "Missing tests")

    writeLines(c("expect_equal(spread(2), 2)", "expect_warning(spread(-1))"), path)
    spread <- function(x) {
        if (x < 0) warning("negative")
        x
    }
    changed <- differential_functions(spread, function(x) x + 1,
        tests = path, checks = list(number = identity),
        replicate = TRUE, jobs = 2)
    expect_equal(changed$coverage$calls, rep(2L, 4))
    expect_equal(sum(changed$differences$objects[changed$differences$check == "number"]), 2L)
    expect_true(any(grepl("negative", changed$differences$detail)))
    expect_equal(nrow(changed$instability), 0L)
    expect_equal(changed$tests$passing, rep("old", 4))

    # A generic and a function from another package, with no mutation of the caller.
    writeLines(c("expect_equal(median(1:3), 2)", "expect_equal(stats::median(1:3), 2)"), path)
    cross <- differential_functions(stats::median, base::length, tests = path, jobs = 2)
    expect_equal(cross$coverage$calls, c(2L, 2L))
    expect_equal(cross$tests$passing, c("old", "old"))
    expect_equal(stats::median(1:3), 2L)
    expect_false(any(nzchar(cross$coverage$errors)))

    writeLines("expect_equal(stats::sd(1:3), 1)", path)
    delegated <- differential_functions(stats::sd, function(x) stats::sd(x) + 1,
        tests = path, jobs = 2)
    expect_equal(delegated$coverage$calls, c(1L, 1L))
    expect_false(any(nzchar(delegated$coverage$errors)))
    expect_equal(delegated$tests$passing, "old")

    writeLines(c("expect_equal(mean(1:3), 2)", "expect_equal(base::mean(1:3), 2)"), path)
    base_result <- differential_functions(base::mean, base::sum, tests = path, jobs = 2)
    expect_equal(base_result$coverage$calls, c(2L, 2L))
    expect_equal(base_result$tests$passing, c("old", "old"))

    writeLines(c("fit <- lm(mpg ~ wt, mtcars)",
        "if (!identical(fit$call[[1]], quote(lm))) stop('changed call')"), path)
    model <- differential_functions(stats::lm, stats::lm, tests = path,
        checks = list(coef = stats::coef), jobs = 2)
    expect_false(any(nzchar(model$coverage$errors)))
    expect_equal(model$coverage$calls, c(1L, 1L))
    expect_true(all(model$results$same))

    if (requireNamespace("testthat", quietly = TRUE)) {
        dir.create("testthat")
        writeLines("spread_helper <- function(x) stats::sd(x)", "testthat/helper.R")
        writeLines(c("test_that('spread', {", "expect_equal(sd(1:3), 1)",
            "expect_equal(spread_helper(1:3), 1)", "})"), "testthat/test-sd.R")
        result <- differential_functions(stats::sd, stats::median, tests = "testthat", jobs = 2)
        expect_equal(result$coverage$calls, c(2L, 2L))
        expect_equal(result$tests$passing, c("old", "old"))
        expect_equal(result$differences$objects, 2L)

        dir.create("tests")
        file.rename("testthat", "tests/testthat")
        writeLines("expect_equal(sd(1:3), 1)", path)
        both <- differential_functions(stats::sd, stats::median, jobs = 2)
        expect_equal(both$coverage$calls, c(1L, 1L, 2L, 2L))
        expect_false(any(nzchar(both$coverage$errors)))
        expect_equal(both$tests$passing, rep("old", 3))
    }
})
