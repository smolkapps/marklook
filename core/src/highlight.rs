use std::fmt::Write;

/// Fast, zero-dependency, single-pass syntax highlighter for common languages.
/// Designed for sub-millisecond highlighting inside Quick Look extensions.
pub fn highlight_code(code: &str, lang: &str, line_numbers: bool, out: &mut String) {
    let norm = normalize_lang(lang);
    let mut highlighted = String::with_capacity(code.len() + code.len() / 2);

    match norm {
        "diff" => highlight_diff(code, &mut highlighted),
        "json" => highlight_json(code, &mut highlighted),
        "yaml" | "toml" => highlight_kv(code, norm == "toml", &mut highlighted),
        "html" | "xml" | "svg" => highlight_markup(code, &mut highlighted),
        "css" | "scss" => highlight_css(code, &mut highlighted),
        "" => push_escaped(code, &mut highlighted),
        _ => highlight_generic(code, norm, &mut highlighted),
    }

    if line_numbers {
        out.push_str("<code class=\"ml-code ml-lines\">");
        emit_lines_balanced(&highlighted, out);
        out.push_str("</code>");
    } else {
        let _ = write!(out, "<code class=\"ml-code language-{}\">", escape_attr(lang));
        out.push_str(&highlighted);
        out.push_str("</code>");
    }
}

/// Splits pre-highlighted HTML (containing flat `<span class="tok-...">...</span>` tokens)
/// into `<span class="ml-line">...</span>` wrappers while closing and reopening any active
/// multiline token span across `\n` boundaries so every line is valid balanced HTML.
fn emit_lines_balanced(highlighted: &str, out: &mut String) {
    let mut active_span: Option<&str> = None;
    let bytes = highlighted.as_bytes();
    let len = bytes.len();
    let mut i = 0;

    out.push_str("<span class=\"ml-line\">");
    while i < len {
        if bytes[i] == b'\n' {
            if active_span.is_some() {
                out.push_str("</span>");
            }
            out.push_str("</span>\n<span class=\"ml-line\">");
            if let Some(open_tag) = active_span {
                out.push_str(open_tag);
            }
            i += 1;
            continue;
        }
        if bytes[i] == b'<' {
            if highlighted[i..].starts_with("<span ") {
                if let Some(gt) = highlighted[i..].find('>') {
                    let tag = &highlighted[i..=i + gt];
                    active_span = Some(tag);
                    out.push_str(tag);
                    i += gt + 1;
                    continue;
                }
            } else if highlighted[i..].starts_with("</span>") {
                active_span = None;
                out.push_str("</span>");
                i += 7;
                continue;
            }
        }
        let next = highlighted[i..]
            .find(|c| c == '\n' || c == '<')
            .map(|p| i + p)
            .unwrap_or(len);
        if next == i {
            let ch = highlighted[i..].chars().next().unwrap();
            out.push(ch);
            i += ch.len_utf8();
        } else {
            out.push_str(&highlighted[i..next]);
            i = next;
        }
    }
    if active_span.is_some() {
        out.push_str("</span>");
    }
    out.push_str("</span>\n");
}

fn normalize_lang(lang: &str) -> &'static str {
    let lower = lang.trim().to_ascii_lowercase();
    match lower.as_str() {
        "rs" | "rust" => "rust",
        "go" | "golang" => "go",
        "py" | "python" | "python3" => "python",
        "js" | "javascript" | "mjs" | "cjs" | "jsx" => "js",
        "ts" | "typescript" | "mts" | "tsx" => "ts",
        "swift" => "swift",
        "c" | "h" => "c",
        "cpp" | "cc" | "cxx" | "hpp" | "c++" | "objc" | "objective-c" => "cpp",
        "sh" | "bash" | "zsh" | "shell" | "fish" => "sh",
        "json" | "jsonc" => "json",
        "yml" | "yaml" => "yaml",
        "toml" => "toml",
        "sql" | "postgres" | "postgresql" | "sqlite" | "mysql" => "sql",
        "html" | "htm" => "html",
        "xml" | "plist" => "xml",
        "svg" => "svg",
        "css" | "scss" | "less" => "css",
        "diff" | "patch" => "diff",
        "java" | "kotlin" | "kt" | "cs" | "csharp" | "zig" | "ruby" | "rb" | "php" => "c",
        _ => "",
    }
}

pub fn push_escaped(s: &str, out: &mut String) {
    push_escaped_utf8(s, out);
}

pub fn escape_html_str(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for ch in s.chars() {
        match ch {
            '&' => out.push_str("&amp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            '"' => out.push_str("&quot;"),
            _ => out.push(ch),
        }
    }
    out
}

fn escape_attr(s: &str) -> String {
    s.chars()
        .filter(|c| c.is_ascii_alphanumeric() || *c == '-' || *c == '_' || *c == '+')
        .collect()
}

fn push_escaped_utf8(s: &str, out: &mut String) {
    for ch in s.chars() {
        match ch {
            '&' => out.push_str("&amp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            '"' => out.push_str("&quot;"),
            _ => out.push(ch),
        }
    }
}

fn highlight_diff(code: &str, out: &mut String) {
    for (idx, line) in code.split('\n').enumerate() {
        if idx > 0 {
            out.push('\n');
        }
        if line.starts_with("+++") || line.starts_with("---") || line.starts_with("@@") {
            out.push_str("<span class=\"tok-meta\">");
            push_escaped_utf8(line, out);
            out.push_str("</span>");
        } else if line.starts_with('+') {
            out.push_str("<span class=\"tok-add\">");
            push_escaped_utf8(line, out);
            out.push_str("</span>");
        } else if line.starts_with('-') {
            out.push_str("<span class=\"tok-del\">");
            push_escaped_utf8(line, out);
            out.push_str("</span>");
        } else {
            push_escaped_utf8(line, out);
        }
    }
}

fn highlight_json(code: &str, out: &mut String) {
    let bytes = code.as_bytes();
    let len = bytes.len();
    let mut i = 0;
    while i < len {
        let b = bytes[i];
        if b == b'"' {
            let start = i;
            i += 1;
            while i < len {
                if bytes[i] == b'\\' && i + 1 < len {
                    i += 1;
                    i += code[i..].chars().next().map(|c| c.len_utf8()).unwrap_or(1);
                } else if bytes[i] == b'"' {
                    i += 1;
                    break;
                } else {
                    i += code[i..].chars().next().map(|c| c.len_utf8()).unwrap_or(1);
                }
            }
            // Look ahead for ':' to distinguish keys from string values
            let mut j = i;
            while j < len && (bytes[j] == b' ' || bytes[j] == b'\t') {
                j += 1;
            }
            let cls = if j < len && bytes[j] == b':' {
                "tok-prop"
            } else {
                "tok-str"
            };
            out.push_str("<span class=\"");
            out.push_str(cls);
            out.push_str("\">");
            push_escaped_utf8(&code[start..i], out);
            out.push_str("</span>");
        } else if b.is_ascii_digit() || (b == b'-' && i + 1 < len && bytes[i + 1].is_ascii_digit()) {
            let start = i;
            i += 1;
            while i < len
                && (bytes[i].is_ascii_digit()
                    || matches!(bytes[i], b'.' | b'e' | b'E' | b'+' | b'-'))
            {
                i += 1;
            }
            out.push_str("<span class=\"tok-num\">");
            out.push_str(&code[start..i]);
            out.push_str("</span>");
        } else if b.is_ascii_alphabetic() {
            let start = i;
            while i < len && bytes[i].is_ascii_alphabetic() {
                i += 1;
            }
            let word = &code[start..i];
            if matches!(word, "true" | "false" | "null") {
                out.push_str("<span class=\"tok-kw\">");
                out.push_str(word);
                out.push_str("</span>");
            } else {
                out.push_str(word);
            }
        } else {
            let ch = code[i..].chars().next().unwrap();
            push_escaped_utf8(&code[i..i + ch.len_utf8()], out);
            i += ch.len_utf8();
        }
    }
}

fn highlight_kv(code: &str, is_toml: bool, out: &mut String) {
    let sep = if is_toml { '=' } else { ':' };
    for (idx, line) in code.split('\n').enumerate() {
        if idx > 0 {
            out.push('\n');
        }
        let trimmed = line.trim_start();
        if trimmed.starts_with('#') {
            out.push_str("<span class=\"tok-cmt\">");
            push_escaped_utf8(line, out);
            out.push_str("</span>");
        } else if is_toml && trimmed.starts_with('[') && trimmed.ends_with(']') {
            out.push_str("<span class=\"tok-kw\">");
            push_escaped_utf8(line, out);
            out.push_str("</span>");
        } else if let Some(pos) = line.find(sep) {
            let key = &line[..pos];
            let rest = &line[pos + 1..];
            out.push_str("<span class=\"tok-prop\">");
            push_escaped_utf8(key, out);
            out.push_str("</span>");
            out.push(sep);
            // Split inline comment
            if let Some(cpos) = rest.find(" #") {
                highlight_kv_val(&rest[..cpos], out);
                out.push_str("<span class=\"tok-cmt\">");
                push_escaped_utf8(&rest[cpos..], out);
                out.push_str("</span>");
            } else {
                highlight_kv_val(rest, out);
            }
        } else {
            push_escaped_utf8(line, out);
        }
    }
}

fn highlight_kv_val(val: &str, out: &mut String) {
    let trimmed = val.trim();
    if trimmed.is_empty() {
        out.push_str(val);
        return;
    }
    let lead = val.len() - val.trim_start().len();
    out.push_str(&val[..lead]);
    let body = &val[lead..];
    if (trimmed.starts_with('"') && trimmed.ends_with('"'))
        || (trimmed.starts_with('\'') && trimmed.ends_with('\''))
    {
        out.push_str("<span class=\"tok-str\">");
        push_escaped_utf8(body, out);
        out.push_str("</span>");
    } else if matches!(trimmed, "true" | "false" | "null" | "~") {
        out.push_str("<span class=\"tok-kw\">");
        push_escaped_utf8(body, out);
        out.push_str("</span>");
    } else if trimmed
        .chars()
        .all(|c| c.is_ascii_digit() || matches!(c, '.' | '-' | '_'))
    {
        out.push_str("<span class=\"tok-num\">");
        push_escaped_utf8(body, out);
        out.push_str("</span>");
    } else {
        push_escaped_utf8(body, out);
    }
}

fn highlight_markup(code: &str, out: &mut String) {
    let bytes = code.as_bytes();
    let len = bytes.len();
    let mut i = 0;
    while i < len {
        if code[i..].starts_with("<!--") {
            let end = code[i..].find("-->").map(|p| i + p + 3).unwrap_or(len);
            out.push_str("<span class=\"tok-cmt\">");
            push_escaped_utf8(&code[i..end], out);
            out.push_str("</span>");
            i = end;
        } else if bytes[i] == b'<' {
            let end = code[i..].find('>').map(|p| i + p + 1).unwrap_or(len);
            let tag = &code[i..end];
            out.push_str("<span class=\"tok-kw\">");
            push_escaped_utf8(tag, out);
            out.push_str("</span>");
            i = end;
        } else {
            let next = code[i..].find('<').map(|p| i + p).unwrap_or(len);
            push_escaped_utf8(&code[i..next], out);
            i = next;
        }
    }
}

fn highlight_css(code: &str, out: &mut String) {
    let bytes = code.as_bytes();
    let len = bytes.len();
    let mut i = 0;
    while i < len {
        if i + 1 < len && bytes[i] == b'/' && bytes[i + 1] == b'*' {
            let end = code[i + 2..]
                .find("*/")
                .map(|p| i + 2 + p + 2)
                .unwrap_or(len);
            out.push_str("<span class=\"tok-cmt\">");
            push_escaped_utf8(&code[i..end], out);
            out.push_str("</span>");
            i = end;
        } else if bytes[i] == b'"' || bytes[i] == b'\'' {
            let q = bytes[i];
            let start = i;
            i += 1;
            while i < len {
                if bytes[i] == b'\\' && i + 1 < len {
                    i += 1;
                    i += code[i..].chars().next().map(|c| c.len_utf8()).unwrap_or(1);
                } else if bytes[i] == q {
                    i += 1;
                    break;
                } else {
                    i += code[i..].chars().next().map(|c| c.len_utf8()).unwrap_or(1);
                }
            }
            out.push_str("<span class=\"tok-str\">");
            push_escaped_utf8(&code[start..i], out);
            out.push_str("</span>");
        } else if bytes[i] == b'#' && i + 1 < len && bytes[i + 1].is_ascii_hexdigit() {
            let start = i;
            i += 1;
            while i < len && bytes[i].is_ascii_hexdigit() {
                i += 1;
            }
            out.push_str("<span class=\"tok-num\">");
            out.push_str(&code[start..i]);
            out.push_str("</span>");
        } else {
            let ch = code[i..].chars().next().unwrap();
            push_escaped_utf8(&code[i..i + ch.len_utf8()], out);
            i += ch.len_utf8();
        }
    }
}

fn highlight_generic(code: &str, lang: &str, out: &mut String) {
    let bytes = code.as_bytes();
    let len = bytes.len();
    let hash_comments = matches!(lang, "python" | "sh");
    let dash_comments = lang == "sql";
    let slash_comments = !hash_comments && !dash_comments;

    let mut i = 0;
    while i < len {
        let b = bytes[i];

        // Line comments
        if slash_comments && b == b'/' && i + 1 < len && bytes[i + 1] == b'/' {
            let end = code[i..].find('\n').map(|p| i + p).unwrap_or(len);
            out.push_str("<span class=\"tok-cmt\">");
            push_escaped_utf8(&code[i..end], out);
            out.push_str("</span>");
            i = end;
            continue;
        }
        if slash_comments && b == b'/' && i + 1 < len && bytes[i + 1] == b'*' {
            let end = code[i + 2..]
                .find("*/")
                .map(|p| i + 2 + p + 2)
                .unwrap_or(len);
            out.push_str("<span class=\"tok-cmt\">");
            push_escaped_utf8(&code[i..end], out);
            out.push_str("</span>");
            i = end;
            continue;
        }
        if hash_comments && b == b'#' {
            let end = code[i..].find('\n').map(|p| i + p).unwrap_or(len);
            out.push_str("<span class=\"tok-cmt\">");
            push_escaped_utf8(&code[i..end], out);
            out.push_str("</span>");
            i = end;
            continue;
        }
        if dash_comments && b == b'-' && i + 1 < len && bytes[i + 1] == b'-' {
            let end = code[i..].find('\n').map(|p| i + p).unwrap_or(len);
            out.push_str("<span class=\"tok-cmt\">");
            push_escaped_utf8(&code[i..end], out);
            out.push_str("</span>");
            i = end;
            continue;
        }

        // Strings
        if b == b'"' || b == b'\'' || (b == b'`' && matches!(lang, "js" | "ts" | "go" | "sh")) {
            // In Rust, skip single-quote lifetimes like 'a or 'static
            if b == b'\'' && lang == "rust" {
                if i + 2 < len && bytes[i + 1] != b'\\' && bytes[i + 2] != b'\'' {
                    out.push('\'');
                    i += 1;
                    continue;
                }
            }
            let q = b;
            let start = i;
            i += 1;
            while i < len {
                if bytes[i] == b'\\' && i + 1 < len {
                    i += 1;
                    i += code[i..].chars().next().map(|c| c.len_utf8()).unwrap_or(1);
                } else if bytes[i] == q {
                    i += 1;
                    break;
                } else if bytes[i] == b'\n' && q != b'`' {
                    break;
                } else {
                    i += code[i..].chars().next().map(|c| c.len_utf8()).unwrap_or(1);
                }
            }
            out.push_str("<span class=\"tok-str\">");
            push_escaped_utf8(&code[start..i], out);
            out.push_str("</span>");
            continue;
        }

        // Numbers
        if b.is_ascii_digit() {
            let start = i;
            i += 1;
            while i < len
                && (bytes[i].is_ascii_alphanumeric() || bytes[i] == b'.' || bytes[i] == b'_')
            {
                i += 1;
            }
            out.push_str("<span class=\"tok-num\">");
            out.push_str(&code[start..i]);
            out.push_str("</span>");
            continue;
        }

        // Identifiers & keywords
        if b.is_ascii_alphabetic() || b == b'_' {
            let start = i;
            i += 1;
            while i < len && (bytes[i].is_ascii_alphanumeric() || bytes[i] == b'_') {
                i += 1;
            }
            let word = &code[start..i];
            if is_keyword(lang, word) {
                out.push_str("<span class=\"tok-kw\">");
                out.push_str(word);
                out.push_str("</span>");
            } else if is_type_name(lang, word) {
                out.push_str("<span class=\"tok-type\">");
                out.push_str(word);
                out.push_str("</span>");
            } else if i < len && bytes[i] == b'(' {
                out.push_str("<span class=\"tok-fn\">");
                out.push_str(word);
                out.push_str("</span>");
            } else {
                out.push_str(word);
            }
            continue;
        }

        // Rust/Swift attributes (#[...] or @...)
        if b == b'@' && matches!(lang, "swift" | "python" | "ts" | "js") {
            let start = i;
            i += 1;
            while i < len && (bytes[i].is_ascii_alphanumeric() || bytes[i] == b'_') {
                i += 1;
            }
            out.push_str("<span class=\"tok-meta\">");
            out.push_str(&code[start..i]);
            out.push_str("</span>");
            continue;
        }

        let ch = code[i..].chars().next().unwrap();
        push_escaped_utf8(&code[i..i + ch.len_utf8()], out);
        i += ch.len_utf8();
    }
}

fn is_keyword(lang: &str, w: &str) -> bool {
    match lang {
        "rust" => matches!(
            w,
            "as" | "async" | "await" | "break" | "const" | "continue" | "crate" | "dyn"
                | "else" | "enum" | "extern" | "false" | "fn" | "for" | "if" | "impl" | "in"
                | "let" | "loop" | "match" | "mod" | "move" | "mut" | "pub" | "ref" | "return"
                | "self" | "Self" | "static" | "struct" | "super" | "trait" | "true" | "type"
                | "unsafe" | "use" | "where" | "while"
        ),
        "go" => matches!(
            w,
            "break" | "case" | "chan" | "const" | "continue" | "default" | "defer" | "else"
                | "fallthrough" | "for" | "func" | "go" | "goto" | "if" | "import"
                | "interface" | "map" | "package" | "range" | "return" | "select" | "struct"
                | "switch" | "type" | "var" | "true" | "false" | "nil"
        ),
        "python" => matches!(
            w,
            "False" | "None" | "True" | "and" | "as" | "assert" | "async" | "await" | "break"
                | "class" | "continue" | "def" | "del" | "elif" | "else" | "except" | "finally"
                | "for" | "from" | "global" | "if" | "import" | "in" | "is" | "lambda"
                | "nonlocal" | "not" | "or" | "pass" | "raise" | "return" | "try" | "while"
                | "with" | "yield" | "match" | "case"
        ),
        "js" | "ts" => matches!(
            w,
            "async" | "await" | "break" | "case" | "catch" | "class" | "const" | "continue"
                | "debugger" | "default" | "delete" | "do" | "else" | "enum" | "export"
                | "extends" | "false" | "finally" | "for" | "from" | "function" | "if"
                | "implements" | "import" | "in" | "instanceof" | "interface" | "let" | "new"
                | "null" | "of" | "package" | "private" | "protected" | "public" | "readonly"
                | "return" | "static" | "super" | "switch" | "this" | "throw" | "true" | "try"
                | "type" | "typeof" | "undefined" | "var" | "void" | "while" | "yield"
        ),
        "swift" => matches!(
            w,
            "actor" | "as" | "async" | "await" | "break" | "case" | "catch" | "class"
                | "continue" | "default" | "defer" | "do" | "else" | "enum" | "extension"
                | "false" | "for" | "func" | "guard" | "if" | "import" | "in" | "init" | "is"
                | "let" | "nil" | "override" | "private" | "protocol" | "public" | "repeat"
                | "return" | "self" | "Self" | "some" | "static" | "struct" | "super"
                | "switch" | "throw" | "throws" | "true" | "try" | "typealias" | "var"
                | "where" | "while"
        ),
        "c" | "cpp" => matches!(
            w,
            "auto" | "bool" | "break" | "case" | "catch" | "char" | "class" | "const"
                | "constexpr" | "continue" | "default" | "delete" | "do" | "double" | "else"
                | "enum" | "extern" | "false" | "float" | "for" | "if" | "inline" | "int"
                | "long" | "namespace" | "new" | "nullptr" | "NULL" | "private" | "protected"
                | "public" | "return" | "short" | "signed" | "sizeof" | "static" | "struct"
                | "switch" | "template" | "this" | "throw" | "true" | "try" | "typedef"
                | "typename" | "union" | "unsigned" | "using" | "virtual" | "void" | "volatile"
                | "while"
        ),
        "sh" => matches!(
            w,
            "if" | "then" | "else" | "elif" | "fi" | "case" | "esac" | "for" | "while"
                | "until" | "do" | "done" | "in" | "function" | "local" | "export" | "return"
                | "exit" | "set" | "unset" | "readonly" | "true" | "false"
        ),
        "sql" => matches!(
            w.to_ascii_uppercase().as_str(),
            "SELECT" | "FROM" | "WHERE" | "INSERT" | "INTO" | "VALUES" | "UPDATE" | "SET"
                | "DELETE" | "CREATE" | "TABLE" | "INDEX" | "DROP" | "ALTER" | "JOIN" | "LEFT"
                | "RIGHT" | "INNER" | "OUTER" | "ON" | "AS" | "AND" | "OR" | "NOT" | "NULL"
                | "IS" | "IN" | "ORDER" | "BY" | "GROUP" | "HAVING" | "LIMIT" | "OFFSET"
                | "DISTINCT" | "UNION" | "ALL" | "PRIMARY" | "KEY" | "FOREIGN" | "REFERENCES"
                | "DEFAULT" | "CASE" | "WHEN" | "THEN" | "ELSE" | "END" | "WITH"
        ),
        _ => false,
    }
}

fn is_type_name(lang: &str, w: &str) -> bool {
    if matches!(lang, "rust") {
        if matches!(
            w,
            "u8" | "u16" | "u32" | "u64" | "u128" | "usize" | "i8" | "i16" | "i32" | "i64"
                | "i128" | "isize" | "f32" | "f64" | "bool" | "char" | "str" | "String"
                | "Vec" | "Option" | "Result" | "Box" | "Arc" | "Rc" | "HashMap" | "HashSet"
        ) {
            return true;
        }
    }
    if matches!(lang, "go") {
        if matches!(
            w,
            "string" | "int" | "int8" | "int16" | "int32" | "int64" | "uint" | "uint8"
                | "uint16" | "uint32" | "uint64" | "uintptr" | "float32" | "float64" | "byte"
                | "rune" | "bool" | "error" | "any"
        ) {
            return true;
        }
    }
    // PascalCase heuristic for Swift/Rust/TS/C++
    if matches!(lang, "rust" | "swift" | "ts" | "cpp") {
        let mut chars = w.chars();
        if let Some(first) = chars.next() {
            if first.is_ascii_uppercase() && chars.any(|c| c.is_ascii_lowercase()) {
                return true;
            }
        }
    }
    false
}
