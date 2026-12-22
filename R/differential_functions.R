#' Differential testing of two functions
#'
#' Run one local suite twice, substituting `new` for `old` on the second run.
#' The tests should call the original function by its usual name. Each run
#' takes place in a fresh R process. No package build or Git checkout is needed.
#'
#' @param old A named function such as `spread` or `stats::sd`. Its name
#'   determines which calls in the tests to replace.
#' @param new A named or anonymous replacement function accepting the calls
#'   made by the tests. Local functions must carry dependencies in their
#'   closure or use qualified calls to installed packages.
#' @inheritParams differential_packages
#' @return A `version_comparison` as returned by [differential_packages()].
#' @details Both unqualified and namespace-qualified calls to the original
#'   package function are supported. Tests should not redefine the target.
#'   Previously copied bindings and calls in child processes are outside
#'   recorder coverage. Check `coverage` to see how many calls were recorded.
#' @section Limits:
#' Functions run in a new R process without the objects in your global
#' environment. Functions which use such objects, or which call themselves by
#' name, fail there unless defined inside [local()]. The error appears in
#' `coverage`.
#'
#' Calls to a base function are replaced only where they are written in the
#' test files. For other packages, copies imported by a third package keep the
#' original function. The limits described in [differential_packages()] on
#' recording and comparing values also apply.
#' @examples
#' \dontrun{
#' # The test files call spread(x).
#' spread <- function(x) max(x) - min(x)
#' alternative <- function(x) diff(range(x))
#' differential_functions(spread, alternative, tests = "inst/tinytest")
#'
#' # Tests calling sd(x) or stats::sd(x) exercise both implementations.
#' differential_functions(stats::sd, function(x, ...) sqrt(stats::var(x, ...)),
#'     tests = "tests/testthat/test-sd.R")
#' }
#' @export
differential_functions <- function(old, new, tests = NULL, checks = NULL,
                                   replicate = FALSE, jobs = 1) {
    old_call <- substitute(old)
    new_call <- substitute(new)
    stopifnot(is.function(old), is.function(new))
    qualified <- is.call(old_call) && is.name(old_call[[1L]]) &&
        as.character(old_call[[1L]]) %in% c("::", ":::")
    if (!qualified && !is.name(old_call))
        stop("Pass a named function as 'old', such as spread or stats::sd")
    name <- as.character(if (qualified) old_call[[3L]] else old_call)
    pkg <- NULL
    if (qualified) {
        pkg <- as.character(old_call[[2L]])
    } else if (is.primitive(old) && identical(get0(name, baseenv()), old)) {
        pkg <- "base"
    } else if (isNamespace(environment(old)) &&
        identical(get0(name, environment(old), inherits = FALSE), old)) {
        pkg <- getNamespaceName(environment(old))
    }
    suite <- cv_tests(tests)
    checks <- cv_checks(checks, jobs, replicate)
    version <- function(expr, fun) list(id = paste(deparse(expr), collapse = " "), implementation = fun)
    versions <- list(old = version(old_call, old), new = version(new_call, new))
    result <- cv_run(versions, pkg, suite, stats::setNames(list(checks), name),
        list(old = character(), new = character()), replicate, jobs)
    if (!any(result$coverage$calls > 0L))
        warning("No calls to '", name, "' recorded. Check the test files and coverage.")
    result
}
