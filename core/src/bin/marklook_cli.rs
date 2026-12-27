use marklook_core::render::{
    render_document, RenderConfig, FLAG_LINE_NUMBERS, FLAG_SHOW_FOOTER, FLAG_SHOW_FRONTMATTER,
};
use std::env;
use std::fs;
use std::io::{self, Read, Write};
use std::process;

fn main() {
    let mut flags = FLAG_SHOW_FOOTER | FLAG_SHOW_FRONTMATTER;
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
            "-h" | "--help" => {
                eprintln!("MarkLook CLI by SmolkApps\nUsage: marklook-cli [--no-footer] [--no-frontmatter] [--line-numbers] [--font-size N] [file.md]");
                return;
            }
            other => file_path = Some(other.to_string()),
        }
    }

    let input = match file_path {
        Some(path) => match fs::read_to_string(&path) {
            Ok(s) => s,
            Err(e) => {
                eprintln!("marklook-cli: failed to read {path}: {e}");
                process::exit(1);
            }
        },
        None => {
            let mut buf = String::new();
            if let Err(e) = io::stdin().read_to_string(&mut buf) {
                eprintln!("marklook-cli: failed to read stdin: {e}");
                process::exit(1);
            }
            buf
        }
    };

    let html = render_document(&input, RenderConfig::from_flags(flags, font_size));
    let mut stdout = io::stdout().lock();
    let _ = stdout.write_all(html.as_bytes());
}
