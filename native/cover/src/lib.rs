use std::{panic::catch_unwind, slice};
use zune_core::options::DecoderOptions;
use zune_core::{bytestream::ZCursor, colorspace::ColorSpace};
use zune_jpeg::JpegDecoder;

// Decode only the common cover formats. The Dart reader handles EXIF
// orientation, other colour spaces and unsupported chroma layouts.
fn decode(data: &[u8], dst: &mut [u8], size: usize) -> Option<()> {
    let options = DecoderOptions::default()
        .set_max_width(4096)
        .set_max_height(4096)
        .set_strict_mode(true);
    let mut decoder = JpegDecoder::new_with_options(ZCursor::new(data), options);
    decoder.decode_headers().ok()?;
    let (w, h) = decoder.dimensions()?;
    if w == 0
        || h == 0
        || w > 4096
        || h > 4096
        || decoder.input_colorspace()? != ColorSpace::YCbCr
        || decoder.exif().is_some()
    {
        return None;
    }
    let mut session = decoder.raw_output();
    let info = session.layout()?;
    if session.num_components()? != 3 || info[0].width != w || info[0].height != h {
        return None;
    }
    // Match the image package's chroma sampling before averaging the
    // source pixels covered by each output pixel. This avoids a full
    // intermediate RGB image and keeps gradients close to Dart's output.
    let shift = match (info[1].width, info[1].height) {
        dims if dims == (w, h) => 0,
        dims if dims == (w.div_ceil(2), h.div_ceil(2)) => 1,
        _ => return None,
    };
    if info[2].width != info[1].width
        || info[2].height != info[1].height
        || info[2].stride != info[1].stride
    {
        return None;
    }
    let mut luma = vec![0; info[0].byte_size];
    let mut blue = vec![0; info[1].byte_size];
    let mut red = vec![0; info[2].byte_size];
    session
        .decode_into_planes(&mut [&mut luma, &mut blue, &mut red])
        .ok()?;
    let dx = w as f64 / size as f64;
    let dy = h as f64 / size as f64;
    for y in 0..size {
        let y0 = (y as f64 * dy) as usize;
        let y1 = (((y + 1) as f64 * dy) as usize).max(y0 + 1);
        for x in 0..size {
            let x0 = (x as f64 * dx) as usize;
            let x1 = (((x + 1) as f64 * dx) as usize).max(x0 + 1);
            let mut sums = [0_u64; 3];
            for row in y0..y1 {
                for col in x0..x1 {
                    let lum = i32::from(luma[row * info[0].stride + col]);
                    let chroma = (row >> shift) * info[1].stride + (col >> shift);
                    let u = i32::from(blue[chroma]) - 128;
                    let v = i32::from(red[chroma]) - 128;
                    let offsets = [359 * v, -88 * u - 183 * v, 454 * u];
                    for (sum, offset) in sums.iter_mut().zip(offsets) {
                        *sum += (lum + (offset >> 8)).clamp(0, 255) as u64;
                    }
                }
            }
            let inv = 1.0 / ((y1 - y0) * (x1 - x0)) as f64;
            let pos = (y * size + x) * 4;
            for c in 0..3 {
                dst[pos + c] = (sums[c] as f64 * inv) as u8;
            }
            dst[pos + 3] = 255;
        }
    }
    Some(())
}
/// # Safety
/// Caller owns disjoint buffers of the specified lengths. src is readable
/// and dst is writable. Neither pointer escapes this synchronous call.
/// Returns 0 for malformed/unsupported images, so callers can use Dart.
#[no_mangle]
pub unsafe extern "C" fn navivibe_cover_rgba_v1(
    src: *const u8,
    len: usize,
    dst: *mut u8,
    cap: usize,
    size: usize,
) -> usize {
    if src.is_null()
        || dst.is_null()
        || len == 0
        || len > 16 * 1024 * 1024
        || !(1..=512).contains(&size)
        || cap < size * size * 4
    {
        return 0;
    }
    let n = size * size * 4;
    catch_unwind(|| {
        let input = unsafe { slice::from_raw_parts(src, len) };
        let output = unsafe { slice::from_raw_parts_mut(dst, n) };
        decode(input, output, size).map_or(0, |()| n)
    })
    .unwrap_or(0)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn reject_bad_inputs() {
        let src = [0xff, 0xd8, 0xff];
        let mut dst = [17u8; 16];
        for (cap, size) in [(16, 0), (16, 513), (15, 2), (16, 2)] {
            assert_eq!(
                unsafe {
                    navivibe_cover_rgba_v1(src.as_ptr(), src.len(), dst.as_mut_ptr(), cap, size)
                },
                0
            );
            assert_eq!(dst, [17; 16]);
        }
    }
}
