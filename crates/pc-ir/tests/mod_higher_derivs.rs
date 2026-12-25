//! Higher derivatives of `mod(a, b)` in the interpreter where the divisor moves with the
//! state. Between two jumps the quotient is constant.

use pc_ir::{Dual, Scalar};

type D2 = Dual<Dual<f64>>;
type D3 = Dual<D2>;

fn num<S: Scalar>(v: f64) -> S {
    S::from_f64(v)
}

fn seed2(x: f64) -> D2 {
    Dual {
        re: Dual { re: x, eps: 1.0 },
        eps: Dual { re: 1.0, eps: 0.0 },
    }
}

fn seed3(x: f64) -> D3 {
    Dual {
        re: seed2(x),
        eps: num(1.0),
    }
}

#[test]
fn a_tiny_divisor_that_follows_the_state_has_zero_higher_derivatives() {
    // mod(-x, x/1e308): the quotient is -1e308 for every x, so the value is 0 and the
    // second and third derivatives are 0.
    for x in [1.0, 0.3, 7.0, 1.0e-3] {
        let v = seed2(x);
        let r = (-v).modulo(v / num(1.0e308));
        assert_eq!(r.eps.eps, 0.0, "second derivative at x={x}: {r:?}");
        let v = seed3(x);
        let r = (-v).modulo(v / num(1.0e308));
        assert_eq!(r.eps.eps.eps, 0.0, "third derivative at x={x}: {r:?}");
    }
}

#[test]
fn the_second_derivative_keeps_the_part_of_the_dividend() {
    // mod(x*x, 3 + x) = x*x - q*(3 + x) with q constant between jumps: the second
    // derivative is exactly 2.
    for i in 1..200 {
        let x = 0.37 * f64::from(i);
        let v = seed2(x);
        let r = (v * v).modulo(num::<D2>(3.0) + v);
        assert_eq!(r.eps.eps, 2.0, "x={x}");
    }
}

#[test]
fn the_first_derivative_is_the_dividend_less_the_quotient_times_the_divisor() {
    for i in 1..200 {
        let x = 0.37 * f64::from(i);
        let v = Dual { re: x, eps: 1.0 };
        let y = num::<Dual<f64>>(3.0) + v;
        let r = (v * v).modulo(y);
        let m = (x * x).modulo(3.0 + x);
        assert_eq!(r.re.to_bits(), m.to_bits(), "x={x}");
        let want = (x * 1.0 + 1.0 * x) + 1.0 * -((x * x - m) / (3.0 + x));
        assert_eq!(r.eps.to_bits(), want.to_bits(), "x={x}");
    }
}
