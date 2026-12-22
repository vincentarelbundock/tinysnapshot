# Executed in a disposable R process with the selected library first.
run_file <- function(task, lib, pkg, functions, extract, here, implementation) {
    source(file.path(here, "capture.R"), local = TRUE)
    libs <- unique(c(lib, .libPaths()))
    .libPaths(libs)
    Sys.setenv(R_LIBS = paste(libs, collapse = .Platform$path.sep))
    runner <- if (task$framework == "testthat") testthat_runner() else tinytest_runner()
    rec <- recorder_new(task$out, functions, extract, runner$location)
    bind <- function(env) NULL
    if (is.null(implementation)) {
        stopifnot(normalizePath(dirname(getNamespaceInfo(loadNamespace(pkg), "path"))) ==
            normalizePath(lib))
        recorded <- rec$install(pkg)
    } else {
        target <- rec$substitute_function(pkg, implementation)
        name <- functions[[1L]]
        recorded <- if (is.null(pkg) || pkg == "base") character() else name
        bind <- function(env) {
            assign(name, target, envir = env)
            # Never change the worker's base namespace.
            if (identical(pkg, "base")) {
                env[["::"]] <- function(package, fun) {
                    if (identical(as.character(substitute(package)), "base") &&
                        identical(as.character(substitute(fun)), name)) return(target)
                    getExportedValue(as.character(substitute(package)), as.character(substitute(fun)))
                }
            }
        }
    }
    if (!is.null(pkg) && pkg != "base")
        suppressPackageStartupMessages(library(pkg, character.only = TRUE))
    # Give each worker a writable copy, including helpers and fixtures.
    wd <- tempfile()
    dir.create(wd)
    if (!all(file.copy(dirname(task$file), wd, recursive = TRUE))) stop("Cannot copy tests")
    file <- file.path(wd, basename(dirname(task$file)), basename(task$file))
    setwd(dirname(file))
    set.seed(1L)
    result <- runner$run(file, pkg, function(env) {
        rec$set_test_env(env)
        bind(env)
    })
    rec$flush()
    events <- list.files(task$out, "^e[0-9]+\\.rds$", full.names = TRUE)
    lost <- rec$lost()
    if (length(lost)) {
        result$errors <- c(result$errors, paste0("Recording incomplete: ",
            paste0(lost, "()", collapse = ", ")))
    } else if (rec$count() != length(events) || !rec$intact(pkg, recorded)) {
        result$errors <- c(result$errors, "Recording incomplete")
    }
    result$events <- events
    result
}

tinytest_runner <- function() {
    pos <- list(expr = NA_integer_, line = NA_integer_)
    runner <- tinytest::run_test_file
    scope <- new.env(parent = environment(runner))
    environment(runner) <- scope
    errors <- character()
    skipped <- FALSE
    # Intercept the runner's top-level evaluation only. Preserve source positions,
    # tinytest's expectation environment, and work done before an expression fails.
    scope$eval <- function(expr, envir) {
        frame <- parent.frame()
        if (is.na(pos$expr)) scope$bind_target(envir)
        pos <<- list(expr = as.integer(frame$i), line = as.integer(frame$o$fst))
        on.exit(skipped <<- isTRUE(frame$o$exit))
        tryCatch(base::eval(expr, envir), error = function(e) {
            errors <<- c(errors, sprintf("line %s: %s", frame$o$fst, conditionMessage(e)))
        })
    }
    run <- function(file, pkg, bind) {
        suppressPackageStartupMessages(library(tinytest))
        scope$bind_target <- bind
        tt <- runner(file, verbose = 0, color = FALSE)
        tests <- lapply(tt, function(x) list(line = as.integer(attr(x, "fst")),
            call = paste(deparse(attr(x, "call")), collapse = " "), pass = as.logical(x)[1]))
        list(tests = tests, errors = errors, skipped = skipped)
    }
    list(run = run, location = function() pos)
}

testthat_runner <- function() {
    tests <- list()
    errors <- blocks <- character()
    skipped <- FALSE

    # Match calls by test description and source line. A helper may have its
    # own source references, so look for the call site in the active test file.
    location <- function() {
        path <- getOption("testthat_path")
        line <- NA_integer_
        for (call in rev(sys.calls())) {
            ref <- attr(call, "srcref")
            if (!is.null(ref) && identical(attr(ref, "srcfile")$filename, path)) {
                line <- ref[[1L]]
                break
            }
        }
        label <- if (length(blocks)) tail(blocks, 1L) else "<file>"
        list(expr = paste(label, line), line = line)
    }

    # Reporter callbacks also see expectations outside test_that() and tests
    # generated at runtime. Nested describe()/it() restores the outer block.
    reporter <- R6::R6Class("ComparisonReporter", inherit = testthat::Reporter,
        public = list(
            start_test = function(context, test) {
                blocks <<- c(blocks, test)
            },
            end_test = function(context, test) {
                blocks <<- head(blocks, -1L)
            },
            add_result = function(context, test, result) {
                line <- if (length(result$srcref)) result$srcref[[1L]] else NA_integer_
                label <- paste(c(context, test), collapse = " / ")
                if (!nzchar(label)) label <- "<file>"
                if (inherits(result, "expectation_skip")) {
                    skipped <<- TRUE
                } else if (inherits(result, "expectation_error")) {
                    errors <<- c(errors, sprintf("%s (line %s): %s", label, line, conditionMessage(result)))
                } else if (inherits(result, c("expectation_success", "expectation_failure"))) {
                    tests[[length(tests) + 1L]] <<- list(line = line, call = label,
                        pass = inherits(result, "expectation_success"))
                }
            }
        ))
    run <- function(file, pkg, bind) {
        env <- testthat::test_env(if (!identical(pkg, "base")) pkg)
        bind(env)
        testthat::test_file(file, package = pkg, env = env, reporter = reporter$new(),
            stop_on_failure = FALSE)
        list(tests = tests, errors = errors, skipped = skipped)
    }
    list(run = run, location = location)
}
