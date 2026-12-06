//! Measurement adapter for the unmodified zterm revision in Cargo.lock.
//! This is a benchmark-only std binary, never part of the assembly executable.
use std::fmt::Write as _;
use std::io::{self, Read, Write};
use zterm::{Cell, Terminal, Theme};

fn normalized(cell: &Cell) -> [u32; 7] {
    let mut attr = u32::from(cell.flags & (zterm::BOLD | zterm::DIM | zterm::ITALIC | zterm::UNDERLINE));
    for (source, target) in [
        (zterm::BLINK, 16),
        (zterm::INVERSE, 32),
        (zterm::HIDDEN, 64),
        (zterm::STRIKE, 128),
    ] {
        if cell.flags & source != 0 { attr |= target; }
    }
    let visible = cell.width != 0;
    [
        if visible { cell.ch as u32 } else { 0 },
        if visible { cell.combining[0] as u32 } else { 0 },
        if visible { cell.combining[1] as u32 } else { 0 },
        cell.fg,
        cell.bg,
        if visible { attr } else { 0 },
        u32::from(cell.width),
    ]
}

fn main() -> io::Result<()> {
    let args: Vec<String> = std::env::args().collect();
    let dump = args.iter().any(|s| s == "--dump-json");
    let cols = 80;
    let rows = 24;
    let cell_bytes = std::mem::size_of::<Cell>();
    let history_budget = 8 * 1024 * 1024;
    let history_rows = history_budget / (cols * cell_bytes);
    if args.iter().any(|s| s == "--describe") {
        println!("{{\"columns\":{cols},\"rows\":{rows},\"cell_bytes\":{cell_bytes},\"history_cell_budget_bytes\":{history_budget},\"history_rows\":{history_rows},\"read_chunk_bytes\":65536,\"checksum_cell_bytes\":24}}");
        return Ok(());
    }
    let theme = Theme {
        foreground: 0xe1e7f0,
        background: 0x161a23,
        palette: [
            0x000000, 0xcd3131, 0x0dbc79, 0xe5e510, 0x2472c8, 0xbc3fbc,
            0x11a8cd, 0xe5e5e5, 0x666666, 0xf14c4c, 0x23d18b, 0xf5f543,
            0x3b8eea, 0xd670d6, 0x29b8db, 0xffffff,
        ],
    };
    // Both implementations enforce an 8 MiB cell-history budget. Their cell
    // sizes differ, therefore the maximum retained row count also differs.
    let mut terminal = Terminal::with_theme(cols, rows, history_rows, theme);
    let mut input = io::stdin().lock();
    let mut buffer = [0_u8; 65536];
    let mut bytes = 0_u64;
    loop {
        let n = match input.read(&mut buffer) {
            Err(e) if e.kind() == io::ErrorKind::Interrupted => continue,
            other => other?,
        };
        if n == 0 { break; }
        terminal.feed(&buffer[..n]);
        bytes += n as u64;
    }
    let cursor = terminal.cursor();
    let mut hash = 14695981039346656037_u64;
    let mut cells = String::new();
    for y in 0..rows {
        for x in 0..cols {
            let values = normalized(terminal.cell(x, y));
            // Match the assembly checksum's exact 24-byte cell format:
            // five u32 values, one u16 attribute, u8 width, and zero padding.
            let mut encoded = [0_u8; 24];
            for (index, value) in values[..5].iter().enumerate() {
                encoded[index * 4..index * 4 + 4].copy_from_slice(&value.to_le_bytes());
            }
            encoded[20..22].copy_from_slice(&(values[5] as u16).to_le_bytes());
            encoded[22] = values[6] as u8;
            for byte in encoded {
                hash = (hash ^ u64::from(byte)).wrapping_mul(1099511628211);
            }
            if dump {
                if !cells.is_empty() { cells.push(','); }
                write!(&mut cells, "[{},{},{},{},{},{},{}]", values[0], values[1],
                    values[2], values[3], values[4], values[5], values[6]).unwrap();
            }
        }
    }
    let output = if dump {
        format!("{{\"columns\":{cols},\"rows\":{rows},\"cursor\":[{},{}],\"cells\":[{cells}]}}\n", cursor.0, cursor.1)
    } else {
        format!("{{\"bytes\":{bytes},\"checksum\":{hash}}}\n")
    };
    io::stdout().write_all(output.as_bytes())
}
