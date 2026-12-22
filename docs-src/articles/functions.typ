#import "/.calepin/calepin.typ" as calepin
#show: calepin.document
#calepin.setup(eval: false, echo: true)
#set document(title: [Comparing functions])
#metadata((title: "Functions", summary: "Run existing tinytest or testthat tests against two R functions.")) <website-metadata>
#title()

Use `differential_functions()` to try a replacement for a single function.
It runs the same local tests twice, once with each implementation. You can
compare local functions or functions from different installed packages.

= Local functions

Suppose you have a function called `spread()` that returns the difference
between the largest and smallest values in a vector. Save these tinytest
expectations in `inst/tinytest/test-spread.R`.

```r
expect_equal(spread(1:3), 2)
expect_equal(spread(c(-1, 3)), 4)
```

Define both functions in your R session and run the comparison.

```r
library(tinysnapshot)

spread <- function(x) max(x) - min(x)
alternative <- function(x) diff(range(x))

report <- differential_functions(
    old = spread,
    new = alternative,
    tests = "inst/tinytest/test-spread.R"
)
print(report)
```

Both runs call `spread()` in the test file. The second run uses
`alternative()` under that name. Leave the function definitions outside the
test file so they do not overwrite the substitution. Pass `old` by the name
used in the tests. The replacement `new` can be named or anonymous.

= Package functions

For example, suppose your testthat files call `sd(x)` or `stats::sd(x)`.
You can try a different implementation without editing those files.

```r
report <- differential_functions(
    old = stats::sd,
    new = function(x, na.rm = FALSE) sqrt(stats::var(x, na.rm = na.rm)),
    tests = "tests/testthat"
)
```

Each file runs in a separate R process. Use qualified calls for package
dependencies and keep local dependencies in the function's closure.
The comparison leaves your installed packages unchanged.

= Limits

- Functions run in a new R process, where variables and functions from your
  global environment do not exist. A function that uses them fails there. This
  includes a function that calls itself by name, because the name is not
  defined in the new process. Define such functions inside `local()` so they
  carry their dependencies.

  ```r
  countdown <- local({
      countdown <- function(n) if (n <= 0) 0 else countdown(n - 1)
      countdown
  })
  ```

- For a function in the base package, only calls written in the test files are
  replaced. Calls made inside packages still use the original.
- For a function in any other package, copies made before the replacement keep
  the original. This includes copies that other packages have imported.
- A test file that defines a function with the same name overwrites the
  replacement.

If a function fails in the new process, the error appears in `report$coverage`.
The limits on recording and comparing values described in
#link("differential.html")[Differential testing] also apply here.

= Results

Start with `report$coverage` to confirm that the tests exercised the target
function. Inspect `report$differences` for changes to return values, warnings,
messages, or errors. Check `report$unmatched` for calls reached on only one side.

See #link("../reference/differential_functions.html")[`differential_functions()`]
for custom checks and repeat runs. To compare whole revisions, see
#link("differential.html")[Package versions].
