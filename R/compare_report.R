# Default comparison. Values come from two processes, so environments never have
# the same identity and must be compared by content. Returns TRUE, FALSE or the
# description given by all.equal().
cv_same <- function(old, new) {
    seen <- list()
    ignored <- c("srcref", "srcfile", "wholeSrcref")
    marker <- ".__tinysnapshot_test__"
    is_test <- function(e) exists(marker, envir = e, inherits = FALSE)
    is_missing <- function(e) identical(e, quote(expr = ))

    # Bindings can be missing arguments, dots, or promises which fail to evaluate.
    fetch <- function(name, env) {
        tryCatch(suppressMessages(suppressWarnings({
            if (name == "...") {
                eval(quote(list(...)), env)
            } else {
                value <- get(name, envir = env, inherits = FALSE)
                list(force(value))
            }
        })), error = function(e) list(deparse(eval(call("substitute", as.name(name), env)))))
    }
    environments <- function(x, y) {
        if (identical(x, y)) return(TRUE)
        special <- function(e) isNamespace(e) || identical(e, globalenv()) ||
            identical(e, baseenv()) || identical(e, emptyenv())
        if (special(x) || special(y)) return(FALSE)
        if (is_test(x) || is_test(y)) return(is_test(x) && is_test(y))
        for (pair in seen) if (identical(pair[[1L]], x) && identical(pair[[2L]], y)) return(TRUE)
        seen[[length(seen) + 1L]] <<- list(x, y)
        names <- ls(x, all.names = TRUE)
        identical(names, ls(y, all.names = TRUE)) &&
            all_same(lapply(names, fetch, x), lapply(names, fetch, y), FALSE)
    }
    all_same <- function(x, y, exact) {
        if (length(x) != length(y)) return(FALSE)
        for (i in seq_along(x)) {
            if (identical(x[[i]], y[[i]])) next
            if (is_missing(x[[i]]) || is_missing(y[[i]])) return(FALSE)
            if (!isTRUE(same(x[[i]], y[[i]], exact))) return(FALSE)
        }
        TRUE
    }
    same_attributes <- function(x, y) {
        a <- attributes(x)
        b <- attributes(y)
        a <- a[!names(a) %in% ignored]
        b <- b[!names(b) %in% ignored]
        if (!identical(names(a), names(b))) return(FALSE)
        # As in all.equal(), the environment of a formula is not part of its value.
        if (is.environment(a[[".Environment"]]) && is.environment(b[[".Environment"]]))
            a[[".Environment"]] <- b[[".Environment"]] <- NULL
        all_same(a, b, TRUE)
    }
    same <- function(x, y, exact) {
        if (identical(x, y)) return(TRUE)
        if (!identical(typeof(x), typeof(y))) return(FALSE)
        if (typeof(x) == "closure") {
            if (is.function(attr(x, "diff_original"))) x <- attr(x, "diff_original")
            if (is.function(attr(y, "diff_original"))) y <- attr(y, "diff_original")
            if (!identical(typeof(x), typeof(y))) return(FALSE)
            if (typeof(x) != "closure") return(identical(x, y))
            return(same_attributes(x, y) &&
                all_same(as.list(formals(x)), as.list(formals(y)), exact) &&
                all_same(list(body(x)), list(body(y)), exact) &&
                environments(environment(x), environment(y)))
        }
        if (!same_attributes(x, y)) return(FALSE)
        if (is.environment(x)) return(environments(x, y))
        if (is.double(x)) {
            if (exact) return(identical(as.vector(unclass(x)), as.vector(unclass(y))))
            if (!identical(attributes(x), attributes(y))) attributes(x) <- attributes(y) <- NULL
            return(all.equal(x, y))
        }
        if (is.list(x) || is.pairlist(x) || is.expression(x)) return(all_same(unclass(x), unclass(y), exact))
        if (is.call(x)) return(all_same(as.list(x), as.list(y), exact))
        if (typeof(x) %in% c("S4", "object")) return(TRUE)
        attributes(x) <- attributes(y) <- NULL
        identical(x, y)
    }
    same(old, new, FALSE)
}

cv_report <- function(tasks, checks_by_function, versions, absent) {
    keyed <- function(events, test = FALSE) {
        if (!length(events)) return(list())
        keys <- vapply(events, function(e) {
            if (test) paste(e$line, e$call) else paste(e$expr, e$fn, e$signature)
        }, "")
        stats::setNames(events, make.unique(keys))
    }
    compare <- function(x, y, fun) {
        if (is.null(x) || is.null(y)) return(list(NA, "not compared"))
        if (x$status != y$status) return(list(FALSE, paste(x$status, "to", y$status)))
        if (x$status == "null") return(list(NA, "not applicable"))
        if (x$status != "ok") return(list(NA, "not compared"))
        a <- x$value
        b <- y$value
        z <- tryCatch(if (is.null(fun)) cv_same(a, b) else fun(a, b),
            error = function(e) NA)
        if (isTRUE(z)) return(list(TRUE, "same"))
        if (!identical(z, FALSE) && !is.character(z)) return(list(NA, "not compared"))
        detail <- if (is.character(z)) paste(z, collapse = " / ") else "values differ"
        if (is.null(fun) && identical(z, FALSE)) {
            if (is.atomic(a) && is.atomic(b) && length(a) == 1L && length(b) == 1L) {
                detail <- paste(deparse(a), "to", deparse(b), collapse = " ")
            } else {
                why <- tryCatch(all.equal(a, b, tolerance = 0), error = function(e) FALSE)
                if (is.character(why)) detail <- paste(why, collapse = " / ")
            }
        }
        if (is.null(fun) && is.character(a) && is.character(b)) {
            removed <- setdiff(a, b)
            added <- setdiff(b, a)
            if (length(removed) || length(added)) detail <- paste(c(
                if (length(removed)) paste("removed", paste(removed, collapse = ", ")),
                if (length(added)) paste("added", paste(added, collapse = ", "))), collapse = ", ")
        }
        list(FALSE, detail)
    }
    rows <- coverage <- unmatched <- passes <- list()
    pairs <- lapply(seq(1L, length(tasks), by = 2L), function(i) i + 0:1)
    repeated <- any(vapply(tasks, function(t) t$run > 1L, logical(1)))
    if (repeated) {
        for (i in seq(1L, length(tasks), by = 4L)) {
            pairs <- c(pairs, list(i + c(0L, 2L), i + c(1L, 3L)))
        }
    }
    for (indices in pairs) {
        pair <- tasks[indices]
        within_side <- identical(pair[[1]]$side, pair[[2]]$side)
        t <- pair[[1]]
        context <- data.frame(file = t$name, run = t$run,
            comparison = if (within_side) t$side else "versions")
        if (!within_side) for (p in pair) {
            r <- p$result
            coverage[[length(coverage) + 1L]] <- data.frame(context, side = p$side,
                calls = length(r$events), skipped = isTRUE(r$skipped),
                errors = paste(r$errors, collapse = " / "))
        }
        events <- lapply(pair, function(p) keyed(Filter(function(e) e$role != "internal",
            lapply(p$result$events, readRDS))))
        tests <- lapply(pair, function(p) keyed(p$result$tests, TRUE))
        for (key in union(names(tests[[1]]), names(tests[[2]]))) {
            pass <- vapply(tests, function(tt) isTRUE(tt[[key]]$pass), logical(1))
            if (sum(pass) == 1L) passes[[length(passes) + 1L]] <- data.frame(context,
                expectation = key, passing = if (within_side) c("run 1", "run 2")[pass] else c("old", "new")[pass])
        }
        for (key in union(names(events[[1]]), names(events[[2]]))) {
            x <- events[[1]][[key]]
            y <- events[[2]][[key]]
            if (is.null(x) || is.null(y)) {
                unmatched[[length(unmatched) + 1L]] <- data.frame(context, call = key,
                    side = if (within_side) {
                        if (is.null(x)) "run 2" else "run 1"
                    } else if (is.null(x)) "new" else "old")
                next
            }
            add <- function(check, result) data.frame(context, fn = x$fn, call = key,
                line = x$line, check = check, same = result[[1]], detail = result[[2]])
            same <- identical(x$conditions, y$conditions) && identical(x$outcome, y$outcome)
            info <- function(e) paste(c(e$outcome, vapply(e$conditions, "[[", "", "message")),
                collapse = " / ")
            rows[[length(rows) + 1L]] <- add("<conditions>", list(same,
                if (same) "same" else paste(info(x), "to", info(y))))
            checks <- checks_by_function[[x$fn]]
            for (check in names(checks)) {
                rows[[length(rows) + 1L]] <- add(check,
                    compare(x$checks[[check]], y$checks[[check]], checks[[check]]$compare))
            }
        }
    }
    bind <- function(x) if (length(x)) do.call(rbind, x) else data.frame()
    results <- bind(rows)
    structure(list(versions = versions, absent = absent, results = results,
        differences = cv_groups(results), instability = results[which(results$comparison != "versions" &
            results$same == FALSE), , drop = FALSE], coverage = bind(coverage), unmatched = bind(unmatched),
        tests = bind(passes)), class = "version_comparison")
}

cv_groups <- function(results) {
    diff <- results[which(results$same == FALSE & results$run == 1 &
        results$comparison == "versions"), , drop = FALSE]
    if (!nrow(diff)) return(data.frame())
    by <- c("fn", "check", "detail")
    counts <- stats::aggregate(list(objects = rep(1L, nrow(diff))),
        diff[by], sum)
    examples <- diff[!duplicated(diff[by]), c(by, "file", "line")]
    merge(counts, examples, by = by)
}

#' @export
print.version_comparison <- function(x, ...) {
    cat("Old:", x$versions$old, "\nNew:", x$versions$new, "\n")
    cov <- x$coverage
    cat(nrow(cov), "file runs;", sum(cov$skipped), "skipped;",
        sum(nzchar(cov$errors)), "with errors;", nrow(x$unmatched), "unmatched calls\n")
    problems <- cov[cov$skipped | nzchar(cov$errors), ]
    if (nrow(problems)) print(problems, row.names = FALSE)
    r <- x$results
    if (nrow(r)) r <- r[r$comparison == "versions", , drop = FALSE]
    if (nrow(r)) {
        status <- ifelse(is.na(r$same), r$detail, ifelse(r$same, "same", "different"))
        print(table(r$check, status, dnn = c("check", "result")))
    }
    if (nrow(x$differences)) {
        for (i in seq_len(nrow(x$differences))) {
            d <- x$differences[i, ]
            cat(sprintf("%s() / %s: %s (%d objects; %s:%s)\n",
                d$fn, d$check, gsub("[[:space:]]+", " ", d$detail),
                d$objects, d$file, d$line))
        }
        if (max(cov$run) == 1) cat("Use replicate = TRUE to investigate random differences.\n")
    } else {
        cat("No differences among compared checks.\n")
        if (nrow(problems)) cat("Some calls may not have been compared. See the skips and errors above.\n")
    }
    if (nrow(x$instability)) cat(nrow(x$instability),
        "checks differed between repeat runs (see $instability).\n")
    if (nrow(x$tests)) print(x$tests, row.names = FALSE)
    invisible(x)
}
