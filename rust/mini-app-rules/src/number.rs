pub fn inset(value: f64) -> String {
    if !value.is_finite() {
        return "0".to_owned();
    }
    let limit = 9_223_372_036_854_775_808.0;
    if value == value.trunc() && value >= -limit && value < limit {
        return (value as i64).to_string();
    }
    let scientific = format!("{value:e}");
    let Some((digits, exponent)) = scientific.split_once('e') else {
        return scientific;
    };
    let exponent: i32 = exponent.parse().unwrap_or(0);
    if exponent >= -4 && value.abs() <= 9_007_199_254_740_992.0 {
        return value.to_string();
    }
    let sign = if exponent < 0 { '-' } else { '+' };
    format!("{digits}e{sign}{:02}", exponent.unsigned_abs())
}
