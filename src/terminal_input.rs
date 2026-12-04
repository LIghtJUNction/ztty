//! Keyboard and clipboard behavior shared by ztty's native frontends.

use alloc::{string::String, vec::Vec};
use zterm::input::{self, Key, KeyAlternates, KeyEvent, Modes, Modifiers};

const KITTY_KEYPAD_FLAGS: u8 = 1 | 2;
const KITTY_REPORT_ALL: u8 = 8;
const PASTE_BRACKETS_LEN: usize = b"\x1b[200~\x1b[201~".len();

/// Append a key event, inserting a literal newline for legacy Shift+Enter.
pub fn encode_key_into(
    key: Key,
    modifiers: Modifiers,
    event: KeyEvent,
    text: &str,
    alternates: Option<KeyAlternates>,
    modes: &Modes,
    output: &mut Vec<u8>,
) {
    let legacy_enter = key == Key::Enter
        || (key == Key::KeypadEnter
            && modes.kitty_keyboard & KITTY_KEYPAD_FLAGS == 0
            && (!modes.app_keypad || modifiers.contains(Modifiers::NUM_LOCK)));
    let shift_only =
        modifiers.0 & !(Modifiers::CAPS_LOCK | Modifiers::NUM_LOCK) == Modifiers::SHIFT;
    if legacy_enter && shift_only && modes.kitty_keyboard & KITTY_REPORT_ALL == 0 {
        if event != KeyEvent::Release {
            encode_paste_into("\n", modes, output);
        }
    } else if let Some(alternates) = alternates {
        input::encode_key_with_alternates_into(
            key, modifiers, event, text, alternates, modes, output,
        );
    } else {
        input::encode_key_into(key, modifiers, event, text, modes, output);
    }
}

/// Append one paste and return its payload length. Every clipboard line
/// ending becomes one LF, including CRLF copied from Windows applications.
pub fn encode_paste_into(text: &str, modes: &Modes, output: &mut Vec<u8>) -> usize {
    let normalized;
    let text = if let Some((first, rest)) = text.split_once('\r') {
        let mut buffer = String::with_capacity(text.len());
        buffer.push_str(first);
        for line in rest.split('\r') {
            buffer.push('\n');
            buffer.push_str(line.strip_prefix('\n').unwrap_or(line));
        }
        normalized = buffer;
        &normalized
    } else {
        text
    };
    let start = output.len();
    input::encode_paste_into(text, modes, output);
    let brackets = if modes.bracketed_paste {
        PASTE_BRACKETS_LEN
    } else {
        0
    };
    let payload_len = output.len() - start - brackets;
    if payload_len == 0 {
        output.truncate(start);
    }
    payload_len
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn legacy_paste_preserves_logical_lines_without_adding_a_trailing_newline() {
        let mut output = Vec::from(b"pending:");
        let length = encode_paste_into("甲\r\n\r\t乙\n  end\x03", &Modes::default(), &mut output);
        assert_eq!(length, "甲\n\n\t乙\n  end".len());
        assert_eq!(output, "pending:甲\n\n\t乙\n  end".as_bytes());
    }

    #[test]
    fn filtered_empty_paste_leaves_pending_bytes_intact() {
        let mut output = Vec::from(b"pending");
        let modes = Modes {
            bracketed_paste: true,
            ..Modes::default()
        };
        assert_eq!(encode_paste_into("\x1b\x03\0", &modes, &mut output), 0);
        assert_eq!(output, b"pending");
    }
}
