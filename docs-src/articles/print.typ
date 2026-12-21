#import "/.calepin/calepin.typ" as calepin
#show: calepin.document
#calepin.setup(eval: false, echo: true)
#set document(title: [Printed output])
#metadata((title: "Printed output", summary: "Review changes in a printed table or model summary.")) <website-metadata>
#title()

= Capture a model summary

Save the following in `inst/tinytest/test-model.R`. Pass the object you
would normally print. The expectation captures the result of calling `print()`.

```r
library(tinytest)
using("tinysnapshot")

fit <- lm(mpg ~ hp + factor(gear), data = mtcars)
expect_snapshot_print(summary(fit), label = "fuel-model")
```

Run `tinytest::run_test_file("inst/tinytest/test-model.R")` from the package
root. The first run fails and writes a reference to
`inst/tinytest/_tinysnapshot/fuel-model.txt`. Check that file into Git
after reviewing it and confirming the second run passes.

= Inspect a change

Remove `hp` from the formula, keep the same label and run the test again.
The diff marks the reference with `<` and the current output with `>`.
Here is an excerpt.

```text
< lm(formula = mpg ~ hp + factor(gear), data = mtcars)
> lm(formula = mpg ~ factor(gear), data = mtcars)
```

The coefficients and residuals also change. To display every failure
when tinytest abbreviates a long report, save the result and print it again.

```r
results <- tinytest::run_test_dir()
print(results, nlong = Inf)
```

If the change is intentional, remove the old text file, rerun to generate
a replacement, and review the Git diff before committing it.

= Ignore incidental formatting

If alignment is unimportant, set `ignore_white_space = TRUE`. To normalize
specific text, supply the same transformation for the current and saved output.

```r
strip_time <- function(x) sub("Elapsed: [0-9.]+s", "Elapsed: ...", x)
expect_snapshot_print("Elapsed: 0.34s", label = "progress",
                      fn_current = strip_time, fn_target = strip_time)
```

See #link("../reference/expect_snapshot_print.html")[`expect_snapshot_print()`]
for display modes and other options.
