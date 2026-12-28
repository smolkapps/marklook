use marklook_core::render::{
    render_document, RenderConfig, Theme, FLAG_LINE_NUMBERS, FLAG_SHOW_FOOTER,
    FLAG_SHOW_FRONTMATTER, THEME_CONTRAST, THEME_GITHUB, THEME_PAPER,
};
use std::env;
use std::fs;
use std::io::{self, Read, Write};
use std::process;

fn main() {
    let mut flags = FLAG_SHOW_FOOTER | FLAG_SHOW_FRONTMATTER | THEME_GITHUB;
    let mut font_size: u16 = 15;
    let mut file_path: Option<String> = None;

    let mut args = env::args().skip(1);
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--no-footer" => flags &= !FLAG_SHOW_FOOTER,
            "--no-frontmatter" => flags &= !FLAG_SHOW_FRONTMATTER,
            "--line-numbers" => flags |= FLAG_LINE_NUMBERS,
            "--font-size" => {
                if let Some(v) = args.next() {
                    font_size = v.parse().unwrap_or(15);
                }
            }
            "--theme" => {
                if let Some(v) = args.next() {
                    flags &= !(0x7 << 4);
                    flags |= match v.to_ascii_lowercase().as_str() {
                        "paper" | "warm" | "warm-paper" => THEME_PAPER,
                        "contrast" | "high-contrast" => THEME_CONTRAST,
                        _ => THEME_GITHUB,
                    };
                }
            }
            "--version" => {
                println!("marklook-cli {}", env!("CARGO_PKG_VERSION"));
                return;
            }
            "-h" | "--help" => {
                eprintln!(
                    "MarkLook CLI {} by SmolkApps\nUsage: marklook-cli [--no-footer] [--no-frontmatter] [--line-numbers] [--font-size N] [--theme github|paper|contrast] [file.md]",
                    env!("CARGO_PKG_VERSION")
                );
                return;
            }
            other => file_path = Some(other.to_string()),
        }
    }

    let raw_bytes = match file_path {
        Some(path) => match fs::read(&path) {
            Ok(b) => b,
            Err(e) => {
                eprintln!("marklook-cli: failed to read {path}: {e}");
                process::exit(1);
            }
        },
        None => {
            let mut buf = Vec::new();
            if let Err(e) = io::stdin().read_to_end(&mut buf) {
                eprintln!("marklook-cli: failed to read stdin: {e}");
                process::exit(1);
            }
            buf
        }
    };

    let input = String::from_utf8_lossy(&raw_bytes);
    let mut cfg = RenderConfig::from_flags(flags, font_size);
    let _ = Theme::GitHub; // ensure Theme import stays wired
    if font_size == 0 {
        cfg.base_font_size = 15;
    }
    let html = render_document(&input, cfg);
    let mut stdout = io::stdout().lock();
    let _ = stdout.write_all(html.as_bytes());
}
