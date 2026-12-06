//! The picture Windows shows for a program, shortcut, folder or file, for the phone's launch keys.
use base64::{engine::general_purpose::STANDARD, Engine};
use std::path::PathBuf;
use windows::{
    core::HSTRING,
    Win32::{
        Foundation::SIZE,
        Graphics::Gdi::{
            DeleteObject, GetDC, GetDIBits, ReleaseDC, BITMAPINFO, BITMAPINFOHEADER, DIB_RGB_COLORS, HBITMAP,
        },
        System::Com::{CoInitializeEx, COINIT_MULTITHREADED},
        UI::Shell::{IShellItemImageFactory, SHCreateItemFromParsingName, SIIGBF_ICONONLY},
    },
};

const SIDE: i32 = 96;

/// "data:<base64 PNG>", the form the phone keeps pictures in. None for web addresses and on any failure.
pub fn of(path: &str) -> Option<String> {
    if path.starts_with("http://") || path.starts_with("https://") {
        return None;
    }
    // SAFETY: the bitmap is ours until deleted, and the buffer matches the size asked for.
    let pixels = unsafe {
        let _ = CoInitializeEx(None, COINIT_MULTITHREADED); // already initialised is fine
        let factory: IShellItemImageFactory = SHCreateItemFromParsingName(&HSTRING::from(path), None).ok()?;
        let bitmap = factory.GetImage(SIZE { cx: SIDE, cy: SIDE }, SIIGBF_ICONONLY).ok()?;
        let pixels = read(bitmap);
        let _ = DeleteObject(bitmap.into());
        pixels?
    };
    Some(format!("data:{}", STANDARD.encode(png_of(pixels)?)))
}

/// (name, full path) of the shortcuts lying in these folders and up to two levels below (Start Menu keeps
/// games in vendor folders), plus the programs directly inside them, for the "from Desktop / Start Menu" picker.
pub fn shortcuts(folders: &[PathBuf]) -> Vec<(String, String)> {
    fn walk(dir: &std::path::Path, depth: u8, top: bool, found: &mut Vec<(String, String)>) {
        for entry in std::fs::read_dir(dir).into_iter().flatten().flatten() {
            let path = entry.path();
            if path.is_dir() {
                if depth > 0 {
                    walk(&path, depth - 1, false, found);
                }
                continue;
            }
            let Some(kind) = path.extension().and_then(|k| k.to_str()).map(str::to_ascii_lowercase) else { continue };
            // Loose programs only at the top: deeper ones are mostly helpers of some install.
            if !(["lnk", "url"].contains(&kind.as_str()) || (top && kind == "exe")) {
                continue;
            }
            let (Some(name), Some(full)) = (path.file_stem().and_then(|n| n.to_str()), path.to_str()) else { continue };
            let low = name.to_lowercase();
            if ["uninstall", "readme", "license", "documentation", "help"].iter().any(|w| low.contains(w)) {
                continue;
            }
            found.push((name.to_owned(), full.to_owned()));
        }
    }
    let mut found = Vec::new();
    for folder in folders {
        walk(folder, 2, true, &mut found);
    }
    found.sort_by_key(|(name, _)| name.to_lowercase());
    found.dedup_by(|a, b| a.0.eq_ignore_ascii_case(&b.0));
    found
}

/// Top-down BGRA rows of a SIDE x SIDE bitmap.
unsafe fn read(bitmap: HBITMAP) -> Option<Vec<u8>> {
    let mut info = BITMAPINFO::default();
    info.bmiHeader = BITMAPINFOHEADER {
        biSize: std::mem::size_of::<BITMAPINFOHEADER>() as u32,
        biWidth: SIDE,
        biHeight: -SIDE,
        biPlanes: 1,
        biBitCount: 32,
        ..Default::default()
    };
    let mut pixels = vec![0u8; (SIDE * SIDE * 4) as usize];
    let screen = GetDC(None);
    let rows = GetDIBits(screen, bitmap, 0, SIDE as u32, Some(pixels.as_mut_ptr().cast()), &mut info, DIB_RGB_COLORS);
    ReleaseDC(None, screen);
    (rows == SIDE).then_some(pixels)
}

/// The shell hands out BGRA with colours already multiplied by alpha; PNG wants plain RGBA.
fn png_of(mut pixels: Vec<u8>) -> Option<Vec<u8>> {
    let opaque = pixels.chunks_exact(4).all(|p| p[3] == 0);
    for p in pixels.chunks_exact_mut(4) {
        p.swap(0, 2);
        // An old icon without an alpha channel is fully visible, not fully clear.
        if opaque {
            p[3] = 255;
        } else if p[3] != 0 {
            let alpha = u16::from(p[3]);
            for c in &mut p[..3] {
                *c = (u16::from(*c) * 255 / alpha).min(255) as u8;
            }
        }
    }
    let mut out = Vec::new();
    let mut encoder = png::Encoder::new(&mut out, SIDE as u32, SIDE as u32);
    encoder.set_color(png::ColorType::Rgba);
    encoder.set_depth(png::BitDepth::Eight);
    encoder.write_header().ok()?.write_image_data(&pixels).ok()?;
    Some(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_shortcuts_and_programs_are_offered_sorted_by_name() {
        let folder = std::env::temp_dir().join(format!("jd-shortcuts-{}", std::process::id()));
        std::fs::create_dir_all(&folder).unwrap();
        for file in ["b.lnk", "A.URL", "notes.txt", "c.exe"] {
            std::fs::write(folder.join(file), "").unwrap();
        }
        let names: Vec<_> = shortcuts(&[folder.clone(), folder.join("missing")]).into_iter().map(|s| s.0).collect();
        std::fs::remove_dir_all(folder).unwrap();
        assert_eq!(names, ["A", "b", "c"]);
    }

    // Reading only: nothing is opened.
    #[test]
    fn a_program_has_a_png_icon_and_a_web_address_has_none() {
        let icon = of("C:\\Windows\\notepad.exe").expect("notepad has an icon");
        let bytes = STANDARD.decode(icon.strip_prefix("data:").unwrap()).unwrap();
        assert_eq!(&bytes[1..4], b"PNG");
        assert!(bytes.len() < 60_000);
        assert_eq!(of("https://example.com"), None);
        assert_eq!(of("C:\\no\\such\\file.exe"), None);
    }
}
