cv_report <- function(tasks, checks_by_function, versions, absent) {
    default <- function(x, y) {
        if (identical(x, y)) return(TRUE)
        if (!identical(typeof(x), typeof(y)) || !identical(attributes(x), attributes(y)))
            return(FALSE)
        if (is.double(x)) return(all.equal(x, y))
        if (is.list(x)) return(length(x) == length(y) &&
            all(vapply(seq_along(x), function(i) isTRUE(default(x[[i]], y[[i]])), logical(1))))
        FALSE
    }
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
        z <- tryCatch(if (is.null(fun)) default(a, b) else fun(a, b),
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
        context <- data.frame(suite = t$suite, file = t$name, run = t$run,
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
    counts <- stats::aggregate(list(objects = rep(1L, nrow(diff)),
        old_tests = as.integer(diff$suite == "old"), new_tests = as.integer(diff$suite == "new")),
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
        print(table(r$suite, r$check, status, dnn = c("suite", "check", "result")))
    }
    if (nrow(x$differences)) {
        for (i in seq_len(nrow(x$differences))) {
            d <- x$differences[i, ]
            cat(sprintf("%s() / %s: %s (%d objects, %d from old tests, %d from new tests; %s:%s)\n",
                d$fn, d$check, gsub("[[:space:]]+", " ", d$detail),
                d$objects, d$old_tests, d$new_tests, d$file, d$line))
        }
        if (max(cov$run) == 1) cat("Use replicate = TRUE to investigate random differences.\n")
    } else cat("No differences among compared checks.\n")
    if (nrow(x$instability)) cat(nrow(x$instability),
        "checks differed between repeat runs (see $instability).\n")
    if (nrow(x$tests)) print(x$tests, row.names = FALSE)
    invisible(x)
}
