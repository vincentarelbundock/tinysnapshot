library(tinysnapshot)
# Values from separate processes never share environments.
same <- function(x, y) {
    copy <- function(x) unserialize(serialize(x, NULL))
    isTRUE(tinysnapshot:::cv_same(copy(x), copy(y)))
}
formula_in <- function(rhs) local(stats::reformulate(rhs, "y", env = environment()))
expect_true(same(formula_in("x"), formula_in("x")))
expect_false(same(formula_in("x"), formula_in("z")))
fit <- function(rhs) local(lm(stats::reformulate(rhs, "mpg", env = environment()), mtcars))
expect_true(same(fit("wt"), fit("wt")))
expect_false(same(fit("wt"), fit("hp")))
adder <- function(x, ..., unused) function(y) x + y
expect_true(same(adder(1, 2), adder(1, 2)))
expect_false(same(adder(1, 2), adder(2, 2)))
expect_false(same(adder(1, 2), adder(1, 3)))
expect_false(same(function(x) x, function(x) x + 1))
expect_false(same(function(x = 1) x, function(x) x))
expect_true(same(function(x) x[, 1], function(x) x[, 1]))
box <- function(value) {
    e <- new.env()
    e$self <- e
    e$value <- value
    e
}
expect_true(same(box(1), box(1)))
expect_false(same(box(1), box(2)))
expect_false(same(list(box("a")), list(box("b"))))
expect_true(same(structure(1, f = formula_in("x")), structure(1 + 1e-10, f = formula_in("x"))))
expect_false(same(structure(1, a = 1), structure(1, a = 1 + 1e-10)))
expect_false(same(1L, 1))
expect_false(same(c(a = 1L), c(b = 1L)))

local({
    root <- tempfile()
    tests <- file.path(root, "inst", "tinytest")
    dir.create(tests, recursive = TRUE)
    on.exit(unlink(root, recursive = TRUE))
    path <- file.path(tests, "test-exit.R")
    writeLines(c("log <- character()", "note <- function(x) log <<- c(log, x)",
        "expect_true(target(1, note) > 0)", "expect_equal(log, c('second', 'third'))",
        "expect_error(target(-1, note), 'negative')"), path)
    # Successive hooks replace each other, are added, or are chosen at run time.
    target <- function(x, note) {
        on.exit(note("first"))
        add <- FALSE
        on.exit(note("second"), add = add)
        local(on.exit(NULL))
        add <- TRUE
        on.exit(note("third"), add = add)
        if (x < 0) stop("negative")
        x
    }
    changed <- target
    body(changed)[[length(body(changed))]] <- quote(x + 1)
    x <- differential_functions(target, changed, tests = path, jobs = 2)
    expect_false(any(nzchar(x$coverage$errors)))
    expect_equal(x$coverage$calls, c(2L, 2L))
    expect_equal(x$results$same, c(TRUE, FALSE, TRUE, NA))

    # A hook replaced indirectly is out of reach, and the report names the function.
    writeLines("expect_true(sneaky(1) > 0)", path)
    sneaky <- function(x) {
        do.call(on.exit, list(NULL), envir = environment())
        x
    }
    lost <- differential_functions(sneaky, sneaky, tests = path, jobs = 2)
    expect_equal(lost$coverage$errors, rep("Recording incomplete: sneaky()", 2))
    expect_stdout(print(lost), "may not have been compared")

    # Environments of the test file are not results, and neither is the recorder.
    writeLines(c("pid <- Sys.getpid()", "f <- function(x) x + pid",
        "local({ time <- pid; keep(function(x) x + time) })",
        "keep(f)", "keep(y ~ x)", "keep(environment())", "keep(keep)"), path)
    keep <- function(x) x
    kept <- differential_functions(keep, keep, tests = path, jobs = 2)
    expect_equal(kept$coverage$calls, c(5L, 5L))
    expect_true(all(kept$results$same))
    model <- differential_functions(stats::lm, stats::lm, tests = {
        writeLines("lm(mpg ~ wt, mtcars)", path)
        path
    }, jobs = 2)
    expect_true(all(model$results$same))
})
