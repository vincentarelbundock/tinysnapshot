# Expectations outside a block and access to unexported package functions.
expect_identical(edition_get(), 3L)
expect_equal(value(input), 2)
expect_true(internal())

test_that("ordinary block", {
    check_value(input)
    expect_equal(value(3), 4)
})

testthat::test_that("qualified single expression",
    testthat::expect_equal(thatfixture::value(4), 4))

describe("outer", {
    describe("inner", {
        it("handles nesting", {
            expect_equal(value(5), 5)
        })
    })
    it("restores the parent", expect_equal(value(6), 6))
})

for (i in 7:8) {
    test_that(paste("generated", i), {
        check_value(i)
    })
}

case <- test_that
case("aliased", {
    for (i in 9:10) expect_equal(value(i), i)
})

test_that("caught conditions", {
    expect_warning(value(-1), "warning")
    expect_error(value(0), "error")
    expect_message(value(-2), "message")
})

test_that("partial skip", {
    skip_if(value(11) == 11)
    expect_equal(value(12), 13)
})

test_that("unexpected error", {
    value(13)
    stop("fixture interruption")
})

test_that("after error", {
    expect_equal(value(13), 13)
})

test_that("nested", {
    test_that("child", expect_equal(value(17), 17))
    expect_equal(value(18), 18)
})

invisible(lapply(19:20, function(n) {
    test_that(paste("mapped", n), expect_equal(value(n), n))
}))

test_that("early exit", {
    if (value(21) == 21) stop("old only")
    check_value(22, 23)
})
test_that("same helper after exit", check_value(22))
