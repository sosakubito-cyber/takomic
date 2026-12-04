//! Moving test pattern: colour bars, a scrolling hue band, a bouncing ball,
//! and a text box with the wall-clock time and frame number. The clock makes
//! it obvious in a screenshot that frames are live, not a frozen image.

use windows::Win32::System::SystemInformation::GetLocalTime;

pub const WIDTH: u32 = 1280;
pub const HEIGHT: u32 = 720;
pub const FPS: u32 = 30;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Format {
    Nv12,
    Rgb32,
}

impl Format {
    pub fn frame_bytes(self) -> u32 {
        match self {
            Format::Nv12 => WIDTH * HEIGHT * 3 / 2,
            Format::Rgb32 => WIDTH * HEIGHT * 4,
        }
    }
}

pub struct Painter {
    rgb: Vec<u32>,
}

impl Painter {
    pub fn new() -> Self {
        Painter {
            rgb: vec![0; (WIDTH * HEIGHT) as usize],
        }
    }

    /// Draws frame `n` and writes it to `dst` (first scanline, `pitch` bytes
    /// between rows; NV12's chroma plane follows the luma plane).
    ///
    /// # Safety
    /// `dst` must point to a buffer large enough for one frame at `pitch`.
    pub unsafe fn render(&mut self, n: u64, format: Format, dst: *mut u8, pitch: i32) {
        self.paint(n);
        match format {
            Format::Rgb32 => self.write_rgb32(dst, pitch),
            Format::Nv12 => self.write_nv12(dst, pitch),
        }
    }

    fn paint(&mut self, n: u64) {
        let w = WIDTH as usize;
        let h = HEIGHT as usize;
        let t = n as f32 / FPS as f32;
        const BARS: [u32; 8] = [
            0xC0C0C0, 0xC0C000, 0x00C0C0, 0x00C000, 0xC000C0, 0xC00000, 0x0000C0, 0x101010,
        ];
        let bars_h = h * 2 / 3;
        for y in 0..h {
            let row = &mut self.rgb[y * w..(y + 1) * w];
            if y < bars_h {
                for (x, px) in row.iter_mut().enumerate() {
                    *px = BARS[x * 8 / w];
                }
            } else {
                // Hue band that scrolls left over time.
                let shift = (t * 240.0) as usize;
                for (x, px) in row.iter_mut().enumerate() {
                    *px = hue(((x + shift) % w) as f32 / w as f32);
                }
            }
        }

        // Bouncing takoyaki-coloured ball.
        let r = 70.0f32;
        let span_x = w as f32 - 2.0 * r;
        let span_y = bars_h as f32 - 2.0 * r;
        let bx = r + tri(t * 0.37) * span_x;
        let by = r + tri(t * 0.53) * span_y;
        let (x0, x1) = ((bx - r) as usize, ((bx + r) as usize).min(w - 1));
        let (y0, y1) = ((by - r) as usize, ((by + r) as usize).min(h - 1));
        for y in y0..=y1 {
            for x in x0..=x1 {
                let dx = x as f32 - bx;
                let dy = y as f32 - by;
                let d2 = dx * dx + dy * dy;
                if d2 <= r * r {
                    // Simple shading: lighter towards the upper left.
                    let l = 1.0 - ((dx + r * 0.4).powi(2) + (dy + r * 0.4).powi(2)).sqrt() / (2.0 * r);
                    let c = |base: f32| (base * (0.55 + 0.6 * l)).clamp(0.0, 255.0) as u32;
                    self.rgb[y * w + x] = (c(205.0) << 16) | (c(120.0) << 8) | c(40.0);
                }
            }
        }

        // Text box.
        let st = unsafe { GetLocalTime() };
        let clock = format!(
            "{:02}:{:02}:{:02}.{:03}",
            st.wHour, st.wMinute, st.wSecond, st.wMilliseconds
        );
        let frame = format!("#{n:06}");
        let scale = 6;
        let lines = ["TAKOMIC CAMERA", clock.as_str(), frame.as_str()];
        let box_x = 40;
        let box_y = bars_h + 20;
        let line_h = 9 * scale;
        let box_w = 14 * 6 * scale + 2 * scale;
        let box_h = lines.len() * line_h + scale;
        for y in box_y..(box_y + box_h).min(h) {
            for x in box_x..(box_x + box_w).min(w) {
                let p = &mut self.rgb[y * w + x];
                *p = (*p >> 2) & 0x3F3F3F; // darken to 25 %
            }
        }
        for (i, line) in lines.iter().enumerate() {
            self.text(box_x + scale, box_y + scale + i * line_h, scale, line, 0xFFFFFF);
        }
    }

    fn text(&mut self, x: usize, y: usize, scale: usize, s: &str, color: u32) {
        let w = WIDTH as usize;
        let h = HEIGHT as usize;
        for (ci, ch) in s.chars().enumerate() {
            let g = glyph(ch);
            for (gy, bits) in g.iter().enumerate() {
                for gx in 0..5 {
                    if bits & (0x10 >> gx) == 0 {
                        continue;
                    }
                    let px = x + (ci * 6 + gx) * scale;
                    let py = y + gy * scale;
                    for yy in py..(py + scale).min(h) {
                        for xx in px..(px + scale).min(w) {
                            self.rgb[yy * w + xx] = color;
                        }
                    }
                }
            }
        }
    }

    unsafe fn write_rgb32(&self, dst: *mut u8, pitch: i32) {
        let w = WIDTH as usize;
        for y in 0..HEIGHT as usize {
            let row = dst.offset(y as isize * pitch as isize) as *mut u32;
            let src = &self.rgb[y * w..(y + 1) * w];
            for (x, px) in src.iter().enumerate() {
                // MFVideoFormat_RGB32 is B, G, R, X in memory.
                row.add(x).write_unaligned(0xFF00_0000 | px);
            }
        }
    }

    unsafe fn write_nv12(&self, dst: *mut u8, pitch: i32) {
        let w = WIDTH as usize;
        let h = HEIGHT as usize;
        let pitch = pitch as isize;
        // BT.709 limited range (the default matrix for HD video).
        for y in 0..h {
            let row = dst.offset(y as isize * pitch);
            for x in 0..w {
                let (r, g, b) = split(self.rgb[y * w + x]);
                let yv = 16 + ((47 * r + 157 * g + 16 * b + 128) >> 8);
                *row.add(x) = yv as u8;
            }
        }
        let uv = dst.offset(h as isize * pitch);
        for y in 0..h / 2 {
            let row = uv.offset(y as isize * pitch);
            for x in 0..w / 2 {
                let (r, g, b) = split(self.rgb[(2 * y) * w + 2 * x]);
                let u = 128 + ((-26 * r - 87 * g + 112 * b + 128) >> 8);
                let v = 128 + ((112 * r - 102 * g - 10 * b + 128) >> 8);
                *row.add(2 * x) = u.clamp(0, 255) as u8;
                *row.add(2 * x + 1) = v.clamp(0, 255) as u8;
            }
        }
    }
}

fn split(px: u32) -> (i32, i32, i32) {
    (((px >> 16) & 0xFF) as i32, ((px >> 8) & 0xFF) as i32, (px & 0xFF) as i32)
}

/// Triangle wave in [0, 1].
fn tri(x: f32) -> f32 {
    let f = x.fract();
    if f < 0.5 {
        f * 2.0
    } else {
        2.0 - f * 2.0
    }
}

fn hue(h: f32) -> u32 {
    let h6 = h * 6.0;
    let i = h6.floor() as i32;
    let f = h6 - i as f32;
    let (r, g, b) = match i.rem_euclid(6) {
        0 => (1.0, f, 0.0),
        1 => (1.0 - f, 1.0, 0.0),
        2 => (0.0, 1.0, f),
        3 => (0.0, 1.0 - f, 1.0),
        4 => (f, 0.0, 1.0),
        _ => (1.0, 0.0, 1.0 - f),
    };
    let c = |v: f32| (v * 200.0 + 30.0) as u32;
    (c(r) << 16) | (c(g) << 8) | c(b)
}

fn glyph(c: char) -> [u8; 7] {
    match c {
        '0' => [0x0E, 0x11, 0x13, 0x15, 0x19, 0x11, 0x0E],
        '1' => [0x04, 0x0C, 0x04, 0x04, 0x04, 0x04, 0x0E],
        '2' => [0x0E, 0x11, 0x01, 0x02, 0x04, 0x08, 0x1F],
        '3' => [0x1F, 0x02, 0x04, 0x02, 0x01, 0x11, 0x0E],
        '4' => [0x02, 0x06, 0x0A, 0x12, 0x1F, 0x02, 0x02],
        '5' => [0x1F, 0x10, 0x1E, 0x01, 0x01, 0x11, 0x0E],
        '6' => [0x06, 0x08, 0x10, 0x1E, 0x11, 0x11, 0x0E],
        '7' => [0x1F, 0x01, 0x02, 0x04, 0x08, 0x08, 0x08],
        '8' => [0x0E, 0x11, 0x11, 0x0E, 0x11, 0x11, 0x0E],
        '9' => [0x0E, 0x11, 0x11, 0x0F, 0x01, 0x02, 0x0C],
        ':' => [0x00, 0x0C, 0x0C, 0x00, 0x0C, 0x0C, 0x00],
        '.' => [0x00, 0x00, 0x00, 0x00, 0x00, 0x0C, 0x0C],
        '#' => [0x0A, 0x0A, 0x1F, 0x0A, 0x1F, 0x0A, 0x0A],
        'A' => [0x0E, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11],
        'C' => [0x0E, 0x11, 0x10, 0x10, 0x10, 0x11, 0x0E],
        'E' => [0x1F, 0x10, 0x10, 0x1E, 0x10, 0x10, 0x1F],
        'I' => [0x0E, 0x04, 0x04, 0x04, 0x04, 0x04, 0x0E],
        'K' => [0x11, 0x12, 0x14, 0x18, 0x14, 0x12, 0x11],
        'M' => [0x11, 0x1B, 0x15, 0x15, 0x11, 0x11, 0x11],
        'O' => [0x0E, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E],
        'R' => [0x1E, 0x11, 0x11, 0x1E, 0x14, 0x12, 0x11],
        'T' => [0x1F, 0x04, 0x04, 0x04, 0x04, 0x04, 0x04],
        _ => [0; 7],
    }
}
