//! Tiny command line front-end for tinyasr.
//!
//!   tinyasr-cli detect --lid tinylid.bin --vad silero_vad.onnx [--threads N]
//!       Reads raw f32le mono 16 kHz PCM from stdin and prints
//!       {"ok":true,"lang":"en","p":0.99} (or {"ok":false,"error":"..."}).
//!
//!   tinyasr-cli transcribe --model lang.tzf --vad silero_vad.onnx --lang en
//!       [--para tinypar.tpar] [--context title] [--threads N] [--beam N]
//!       Reads raw f32le mono 16 kHz PCM from stdin and prints one JSON line
//!       per decoded piece:
//!       {"type":"piece","start":0.0,"end":2.5,"text":"...","words":[...]}
//!       followed by {"type":"done"} when the audio has ended.
//!
//! Errors are printed as one JSON line and the process exits with status 1.

use std::collections::HashMap;
use std::io::{self, Read, Write};

use tinyasr::{Models, Transcription};

fn esc(value: &str, out: &mut String) {
    out.push('"');
    for ch in value.chars() {
        match ch {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c if (c as u32) < 0x20 => {
                out.push_str(&format!("\\u{:04x}", c as u32));
            }
            c => out.push(c),
        }
    }
    out.push('"');
}

fn number(value: f32) -> String {
    if value.is_finite() {
        format!("{:.3}", value)
    } else {
        "0.000".to_string()
    }
}

fn word_json(word: &tinyasr::Word, out: &mut String) {
    out.push_str("{\"text\":");
    esc(&word.text, out);
    out.push_str(",\"start\":");
    out.push_str(&number(word.start));
    out.push_str(",\"end\":");
    out.push_str(&number(word.end));
    if word.join {
        out.push_str(",\"join\":true");
    }
    out.push('}');
}

fn words_json(words: &[tinyasr::Word], out: &mut String) {
    out.push('[');
    for (index, word) in words.iter().enumerate() {
        if index > 0 {
            out.push(',');
        }
        word_json(word, out);
    }
    out.push(']');
}

fn piece_text(words: &[tinyasr::Word]) -> String {
    let mut text = String::new();
    for word in words {
        if word.text == "\n" || word.text == "\n\n" {
            text.push_str(&word.text);
            continue;
        }
        if !text.is_empty() && !word.join && !text.ends_with('\n') {
            text.push(' ');
        }
        text.push_str(&word.text);
    }
    text
}

fn emit_piece<W: Write>(out: &mut W, words: &[tinyasr::Word]) -> io::Result<()> {
    if words.is_empty() {
        return Ok(());
    }
    let start = words
        .iter()
        .map(|w| w.start)
        .filter(|v| v.is_finite())
        .fold(f32::INFINITY, f32::min);
    let end = words
        .iter()
        .map(|w| w.end)
        .filter(|v| v.is_finite())
        .fold(0.0f32, f32::max);
    let start = if start.is_finite() { start } else { 0.0 };
    let text = piece_text(words);
    let mut json = String::new();
    json.push_str("{\"type\":\"piece\",\"start\":");
    json.push_str(&number(start));
    json.push_str(",\"end\":");
    json.push_str(&number(end));
    json.push_str(",\"text\":");
    esc(&text, &mut json);
    json.push_str(",\"words\":");
    words_json(words, &mut json);
    json.push('}');
    writeln!(out, "{}", json)?;
    out.flush()
}

fn fail(message: &str) -> ! {
    let mut json = String::from("{\"ok\":false,\"error\":");
    esc(message, &mut json);
    json.push('}');
    println!("{}", json);
    std::process::exit(1);
}

fn parse_args() -> (String, HashMap<String, String>) {
    let args: Vec<String> = std::env::args().skip(1).collect();
    if args.is_empty() {
        eprintln!("usage: tinyasr-cli <detect|transcribe> [--option value ...]");
        std::process::exit(2);
    }
    let command = args[0].clone();
    let mut options = HashMap::new();
    let mut index = 1;
    while index < args.len() {
        let arg = &args[index];
        if let Some(key) = arg.strip_prefix("--") {
            let (key, value) = if let Some((name, value)) = key.split_once('=') {
                (name.to_string(), value.to_string())
            } else {
                index += 1;
                let Some(value) = args.get(index) else {
                    eprintln!("missing value for --{}", key);
                    std::process::exit(2);
                };
                (key.to_string(), value.clone())
            };
            options.insert(key, value);
            index += 1;
        } else {
            eprintln!("unexpected argument: {}", arg);
            std::process::exit(2);
        }
    }
    (command, options)
}

fn need<'a>(options: &'a HashMap<String, String>, key: &str) -> &'a str {
    match options.get(key) {
        Some(value) if !value.is_empty() => value.as_str(),
        _ => {
            eprintln!("missing --{}", key);
            std::process::exit(2);
        }
    }
}

fn threads(options: &HashMap<String, String>, default: usize) -> usize {
    options
        .get("threads")
        .and_then(|value| value.parse::<usize>().ok())
        .unwrap_or(default)
}

fn read_samples(
    reader: &mut impl Read,
    pending: &mut Vec<u8>,
    out: &mut Vec<f32>,
) -> io::Result<usize> {
    out.clear();
    let mut buffer = [0u8; 64 * 1024];
    let n = reader.read(&mut buffer)?;
    if n == 0 {
        return Ok(0);
    }
    pending.extend_from_slice(&buffer[..n]);
    let whole = pending.len() / 4 * 4;
    out.reserve(whole / 4);
    for chunk in pending[..whole].chunks_exact(4) {
        out.push(f32::from_le_bytes([chunk[0], chunk[1], chunk[2], chunk[3]]));
    }
    pending.drain(..whole);
    Ok(n)
}

fn detect(options: &HashMap<String, String>) -> io::Result<()> {
    let lid_path = need(options, "lid");
    let vad_path = need(options, "vad");
    let mut audio = Vec::new();
    let mut raw = Vec::new();
    io::stdin().read_to_end(&mut raw)?;
    for chunk in raw.chunks_exact(4) {
        audio.push(f32::from_le_bytes([chunk[0], chunk[1], chunk[2], chunk[3]]));
    }
    if audio.is_empty() {
        fail("no audio on stdin");
    }
    let lid_bytes = match std::fs::read(lid_path) {
        Ok(bytes) => bytes,
        Err(_) => fail("cannot read tinylid model"),
    };
    let mut model = match tinyasr::lid::Model::from_bytes(&lid_bytes) {
        Ok(model) => model,
        Err(error) => fail(error),
    };
    let vad_bytes = match std::fs::read(vad_path) {
        Ok(bytes) => bytes,
        Err(_) => fail("cannot read VAD model"),
    };
    if let Err(error) = model.set_vad(&vad_bytes) {
        fail(error);
    }
    let count = threads(options, 4);
    model.set_threads(count);
    match model.detect(&audio, &[]) {
        Some((lang, probability)) => {
            let mut json = String::from("{\"ok\":true,\"lang\":");
            esc(&lang, &mut json);
            json.push_str(",\"p\":");
            json.push_str(&number(probability));
            json.push('}');
            println!("{}", json);
            Ok(())
        }
        None => fail("no speech detected"),
    }
}

fn transcribe(options: &HashMap<String, String>) -> io::Result<()> {
    let model_path = need(options, "model");
    let vad_path = need(options, "vad");
    let lang = need(options, "lang");
    let mut models = match Models::load_file(model_path, vad_path) {
        Ok(models) => models,
        Err(error) => fail(error),
    };
    if let Some(para) = options.get("para").filter(|value| !value.is_empty()) {
        if let Err(error) = models.set_para_file(Some(std::path::Path::new(para))) {
            fail(error);
        }
    }
    models.set_threads(threads(options, 4));
    let beam = options
        .get("beam")
        .and_then(|value| value.parse::<usize>().ok())
        .filter(|value| *value > 0)
        .unwrap_or(tinyasr::DEFAULT_BEAM);
    let mut transcription = match Transcription::new(&models, lang, beam) {
        Ok(transcription) => transcription,
        Err(error) => fail(&error),
    };
    if let Some(context) = options
        .get("context")
        .filter(|value| !value.trim().is_empty())
    {
        transcription.set_context(&[(context.as_str(), 2.0)], tinyasr::DEFAULT_CONTEXT_SCORE);
    }
    let stdout = io::stdout();
    let mut out = stdout.lock();
    let mut pending = Vec::new();
    let mut samples = Vec::new();
    let mut stdin = io::stdin();
    loop {
        let n = read_samples(&mut stdin, &mut pending, &mut samples)?;
        if n == 0 {
            break;
        }
        if samples.is_empty() {
            continue;
        }
        transcription.push(&samples);
        while let Some(words) = transcription.next() {
            emit_piece(&mut out, &words)?;
        }
    }
    transcription.finish();
    while let Some(words) = transcription.next() {
        emit_piece(&mut out, &words)?;
    }
    writeln!(out, "{{\"type\":\"done\"}}")?;
    out.flush()
}

fn main() {
    let (command, options) = parse_args();
    let result = match command.as_str() {
        "detect" => detect(&options),
        "transcribe" => transcribe(&options),
        _ => {
            eprintln!("unknown command: {}", command);
            std::process::exit(2);
        }
    };
    if let Err(error) = result {
        fail(&error.to_string());
    }
}
