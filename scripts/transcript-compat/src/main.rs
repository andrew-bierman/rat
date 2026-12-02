#[cfg(not(any(feature = "agent-transcript-core", feature = "txcript")))]
compile_error!("Enable agent-transcript-core or txcript");

use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::{
    env,
    error::Error,
    fs, io,
    path::{Path, PathBuf},
};

#[derive(Deserialize)]
struct Case {
    name: String,
    fixture: PathBuf,
    thread: String,
}

#[derive(Serialize)]
struct Turn {
    role: &'static str,
    text: String,
}

impl Turn {
    fn from_text_parts<'a>(
        role: &'static str,
        parts: impl Iterator<Item = &'a str>,
    ) -> Option<Self> {
        let text = parts.collect::<Vec<_>>().join("\n");
        (!text.is_empty()).then_some(Self { role, text })
    }
}

type ParseResult = Result<Value, Box<dyn Error>>;

fn main() -> Result<(), Box<dyn Error>> {
    let mut args = env::args_os().skip(1);
    let manifest = match (args.next(), args.next()) {
        (Some(path), None) => PathBuf::from(path),
        _ => return Err("usage: rat-transcript-compat <cases.json>".into()),
    };
    let cases: Vec<Case> = serde_json::from_slice(&fs::read(&manifest)?)?;
    let fixture_dir = manifest.parent().unwrap_or_else(|| Path::new("."));
    let mut stdout = io::BufWriter::new(io::stdout().lock());

    for case in cases {
        let path = fixture_dir.join(&case.fixture);
        let bytes = fs::read(&path).map_err(|error| {
            io::Error::new(error.kind(), format!("{}: {error}", path.display()))
        })?;
        #[cfg(feature = "agent-transcript-core")]
        write_result(
            &mut stdout,
            &case,
            "agent-transcript-core",
            parse_agent_core(&case, &bytes),
        )?;
        #[cfg(feature = "txcript")]
        write_result(&mut stdout, &case, "txcript", parse_txcript(&bytes))?;
    }
    io::Write::flush(&mut stdout)?;
    Ok(())
}

fn write_result(
    mut stdout: impl io::Write,
    case: &Case,
    candidate: &str,
    result: ParseResult,
) -> io::Result<()> {
    let result = result.unwrap_or_else(|error| json!({ "error": error.to_string() }));
    serde_json::to_writer(
        &mut stdout,
        &json!({
            "case": case.name,
            "candidate": candidate,
            "requested_thread": case.thread,
            "result": result,
        }),
    )?;
    writeln!(stdout)
}

#[cfg(feature = "agent-transcript-core")]
fn parse_agent_core(case: &Case, bytes: &[u8]) -> ParseResult {
    use agent_transcript_core::{
        AgentMessageRole, AgentTranscriptKind, AgentTranscriptPart, SessionCore, SourceRecords,
    };

    let mut core = SessionCore::new(AgentTranscriptKind::Codex, &case.thread);
    let binding = core.bind_source(
        case.fixture.display().to_string(),
        format!("fixture:{}", case.name),
        bytes.len() as u64,
    )?;
    let ingest = core.ingest(SourceRecords::Jsonl {
        generation: binding.source_generation,
        bytes,
    });
    let state = core.state();
    let turns: Vec<_> = state
        .messages
        .iter()
        .filter_map(|message| {
            let role = match message.role {
                AgentMessageRole::User => "user",
                AgentMessageRole::Assistant => "assistant",
            };
            let parts = message.parts.iter().filter_map(|part| match part {
                AgentTranscriptPart::Text { text, .. } => Some(text.as_str()),
                _ => None,
            });
            Turn::from_text_parts(role, parts)
        })
        .collect();
    let progress = ingest.as_ref().ok().and_then(|result| result.file_progress);
    let message_errors: Vec<_> = state
        .messages
        .iter()
        .filter_map(|message| {
            message
                .error
                .as_ref()
                .map(|error| json!({ "id": message.id, "error": error }))
        })
        .collect();
    Ok(json!({
        "turns": turns,
        "messages": state.messages.len(),
        "state_session_id": state.session_id,
        "session_info_id": state.info.map(|info| info.id),
        "status": format!("{:?}", state.status),
        "error": state.error,
        "ingest_error": ingest.as_ref().err().map(ToString::to_string),
        "message_errors": message_errors,
        "malformed_records": ingest.ok().map(|result| result.malformed_records),
        "received_bytes": progress.map(|progress| progress.received_offset),
        "committable_bytes": progress.map(|progress| progress.committable_offset),
    }))
}

#[cfg(feature = "txcript")]
fn parse_txcript(bytes: &[u8]) -> ParseResult {
    use txcript::{
        Codec, Common, TextCodec, Transcript,
        common::{Block, Role},
        harness::codex::Codex,
    };

    let native = Codex::from_text(std::str::from_utf8(bytes)?)?;
    let transcript: Transcript<Common> = Codex::to_common(&native)?;
    let turns: Vec<_> = transcript
        .body
        .iter()
        .filter_map(|message| {
            let role = match message.role {
                Role::User => "user",
                Role::Assistant => "assistant",
            };
            let parts = message.content.iter().filter_map(|part| match part {
                Block::Text { text } => Some(text.as_str()),
                _ => None,
            });
            Turn::from_text_parts(role, parts)
        })
        .collect();
    Ok(json!({
        "turns": turns,
        "messages": transcript.body.len(),
        "session_id": transcript.meta.id,
        "decoded_records": native.body.len(),
    }))
}
