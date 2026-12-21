#import "/.calepin/calepin.typ" as calepin
#show: calepin.document
#calepin.setup(eval: false, echo: true)
#set document(title: [Differential testing])
#metadata((title: "Differential testing", summary: "Compare two R functions or two package versions with tinytest or testthat.")) <website-metadata>
#title()

Differential testing means giving the same inputs to two implementations
and comparing their results. You might compare two functions that perform
the same task or two versions of a package.

The development version of tinysnapshot offers two ways to reuse your
existing tinytest or testthat suite.

- #link("../reference/differential_functions.html")[`differential_functions()`] compares two R functions.
- #link("../reference/differential_packages.html")[`differential_packages()`] compares two versions of the same package.

= Why?

When we refactor a package, we often want the results users see to stay
exactly the same. AI-assisted coding makes it easy to rewrite large parts
of a package in minutes. How can we tell whether anything changed for users?

Consider #link("https://marginaleffects.com/")[`marginaleffects`]. Its R test
suite includes more than 1,500 unit tests covering a wide range of models,
datasets, and argument combinations. For example, one test checks whether
the standard errors returned by `slopes()` agree with those calculated independently using an analytical
formula. That gives us confidence in the accuracy of the standard errors,
but it leaves much of the information returned by `slopes()` unchecked.
A column could disappear, a variable could change type, an attribute could
be lost, or a new warning could appear, and the test would still pass.

The test suite already gives us a large collection of realistic function
calls. We can reuse those calls to compare entire return values, errors,
warnings, and messages, even when every unit test passes.

= Functions

Suppose a proposed change rounds standard errors to two decimal places.
A test that checks the result is positive will still pass. Save this
tinytest example in `inst/tinytest/test-se.R`.

```r
expect_true(se(c(1, 2, 4)) > 0)
```

In your R session, define both implementations and run the comparison.

```r
library(tinysnapshot)

se <- function(x) sd(x) / sqrt(length(x))
rounded_se <- function(x) round(sd(x) / sqrt(length(x)), 2)

report <- differential_functions(
    old = se,
    new = rounded_se,
    tests = "inst/tinytest/test-se.R"
)
print(report)
```

The test calls `se()` in both runs. The second run substitutes `rounded_se()`.
Both results are positive, but `report$differences` flags the change from
approximately 0.8819 to 0.88. See #link("functions.html")[Functions] for
examples using installed packages.

= Package versions

Install the dependencies needed to build and test both versions.

== Git revisions

Run these examples from the package repository. Both `old` and `new` accept
branch names, tags, or commit hashes. By default, `new = "."` uses the current
working directory, including uncommitted changes. All three examples use
the tests in your working directory.

```r
library(tinysnapshot)

# Compare two branches
differential_packages(old = "main", new = "refactor")

# Compare the last commit with its parent
differential_packages(old = "HEAD~1", new = "HEAD")

# Compare main with the working tree
report <- differential_packages("main")
print(report)
```

== Local packages

You can also compare two local source directories for the same package
without using Git. Each directory should contain a `DESCRIPTION` file.
Start local paths with `./`, `../`, `~/`, `/`, or a Windows drive prefix.
Here we use the tests from the second directory for both packages.

```r
report <- differential_packages(
    old = "~/repos/pkg-old",
    new = "./pkg-new",
    tests = "./pkg-new/tests/testthat"
)
print(report)
```

= Tests

Both comparisons run all available suites in `inst/tinytest` and
`tests/testthat` under the current working directory. If you set
`package = "r"` in `differential_packages()`, discovery starts under `./r`.
To run just one suite, pass its directory to `tests`.
For testthat, install version 3.3.2 or later.

```r
# One tinytest file
differential_packages("main", tests = "inst/tinytest/test-fit.R")

# The complete testthat suite
differential_packages("main", tests = "tests/testthat")

# Files from both suites
differential_packages("main", "HEAD", tests = c(
    "inst/tinytest/test-fit.R",
    "tests/testthat/test-predict.R"
))
```

Explicit `tests` paths always start at the current working directory, even
when `package` points to a subdirectory. You can also use `../`, `~/`, or
absolute paths. To use tests from another branch, check it out in a separate
Git worktree and point `tests` at its test directory.

```r
differential_packages("main", tests = "../baseline/inst/tinytest")
```

Each file must be under a directory named `tinytest` or `testthat`.
The nearest such directory determines the runner.
Each file runs in a fresh R process with a copy
of its directory, including helpers and fixtures.

= Checks

Full return values can include timestamps, fitted models or other attributes
that vary across runs. From the root of the
#link("https://marginaleffects.com/")[`marginaleffects`] repository, this example checks
column names and row counts while ignoring `rowid` only for `datagrid()`.

```r
report <- differential_packages(
    "main",
    package = "r",
    functions = list(
        datagrid = c("grid_columns", "rows"),
        predictions = c("columns", "rows")
    ),
    checks = list(
        columns = colnames,
        rows = nrow,
        grid_columns = function(x) setdiff(colnames(x), "rowid")
    ),
    replicate = TRUE,
    jobs = 2
)
```

= Report

+ Start with `report$coverage`. Check errors and skips before drawing
  conclusions. A skip can affect just one block in a testthat file.
+ Inspect `report$differences` for grouped changes with counts and example
  lines. Use `report$results` to inspect each matched call.
+ Check `report$tests` for expectations passing on one side and
  `report$unmatched` for calls seen on only one side. An error can prevent
  later calls from running.
+ With `replicate = TRUE`, inspect `report$instability` to see which checks
  changed between runs of the same version.

= Example

Using the local tests in the insight repository, compare two revisions
that differ in grid construction and handling of missing values. The extractor removes the
attached model so variation in fitting times does not obscure the grid.

```r
report <- differential_packages(
    "78cdae00", "068e0a11",
    tests = c("tests/testthat/test-get_datagrid.R",
              "tests/testthat/test-is-empty-object.R"),
    functions = c("get_datagrid", "is_empty_object", "export_table"),
    checks = list(grid = function(x) {
        attr(x, "model") <- NULL
        x
    })
)
```

One run matched 868 calls and found 16 expectations that passed only on
the newer revision. For example, `get_datagrid()` previously raised an error
for an interquartile range with missing values. The newer version returned
a grid. Counts can vary with the optional dependencies installed.

See #link("../reference/differential_packages.html")[`differential_packages()`]
for matching rules and custom comparators.
