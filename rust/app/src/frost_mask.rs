loom_bridge::border! {
    fill telegram_frost_mask = mask;
}

fn mask(_: u64, input: &[u8], output: &mut [u8]) -> bool {
    let Some((header, pixels)) = input.split_first_chunk::<32>() else {
        return false;
    };
    let (words, _) = header.as_chunks::<8>();
    let [width, height, row, radius] = [0, 1, 2, 3].map(|index| u64::from_le_bytes(words[index]));
    let (Ok(width), Ok(height), Ok(row)) = (
        usize::try_from(width),
        usize::try_from(height),
        usize::try_from(row),
    ) else {
        return false;
    };
    match telegram_frost_mask::mask(pixels, width, height, row, f64::from_bits(radius)) {
        Some(result) if result.len() == output.len() => {
            output.copy_from_slice(&result);
            true
        }
        _ => false,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn input(width: u64, height: u64, row: u64, pixels: &[u8]) -> Vec<u8> {
        let mut input = [width, height, row, 1.0f64.to_bits()]
            .map(u64::to_le_bytes)
            .concat();
        input.extend_from_slice(pixels);
        input
    }

    #[test]
    fn a_full_picture_loses_its_rim() {
        let mut output = [1; 36];
        assert!(mask(0, &input(3, 3, 12, &[255; 36]), &mut output));
        let expected: [u8; 36] = std::array::from_fn(|index| if index == 19 { 255 } else { 0 });
        assert_eq!(output, expected);
    }

    #[test]
    fn a_wrong_size_is_refused() {
        let mut output = [0; 36];
        assert!(!mask(0, &[0; 31], &mut output));
        assert!(!mask(0, &input(3, 3, 12, &[0; 35]), &mut output));
        assert!(!mask(0, &input(4, 3, 12, &[0; 36]), &mut output));
        assert!(!mask(0, &input(3, 3, 12, &[0; 36]), &mut output[..35]));
    }
}
