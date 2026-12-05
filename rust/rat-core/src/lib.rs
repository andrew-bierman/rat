#[cfg(feature = "acp-wire")]
pub mod wire;

use std::{
    fmt,
    fs::{File, OpenOptions},
    io::{self, Read, Write},
    os::unix::fs::OpenOptionsExt,
    path::Path,
};

/// Backend contract for one connected ACP adapter. Restore must use only the supplied ID.
pub trait Acp {
    fn new_session(&mut self) -> Result<String, Failure>;
    fn restore_exact(&mut self, session: &str) -> Result<(), Failure>;
    fn prompt(&mut self, session: &str, text: &str) -> Result<PromptReply, Failure>;
}

pub struct PromptReply {
    pub text: String,
    pub cancelled: bool,
}

#[derive(Debug)]
pub enum Failure {
    Storage(io::Error),
    InvalidJournal,
    InvalidField,
    BindingMismatch,
    UnresolvedTurn,
    ResumeUnavailable,
    ResumeUnsupported,
    AgentFailed,
    Cancelled,
}

impl fmt::Display for Failure {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Storage(error) => write!(f, "Journal access failed: {error}"),
            Self::InvalidJournal => f.write_str("Invalid Rat journal"),
            Self::InvalidField => f.write_str("Empty identifier or unsupported NUL byte"),
            Self::BindingMismatch => f.write_str("Rex origin differs from the saved binding"),
            Self::UnresolvedTurn => f.write_str("Previous prompt outcome is unknown"),
            Self::ResumeUnavailable => f.write_str("The saved ACP session cannot be restored"),
            Self::ResumeUnsupported => f.write_str("The agent does not advertise ACP session/resume or session/load"),
            Self::Cancelled => f.write_str("ACP turn cancelled"),
            Self::AgentFailed => f.write_str("ACP agent request failed"),
        }
    }
}

impl std::error::Error for Failure {}

impl From<io::Error> for Failure {
    fn from(error: io::Error) -> Self {
        Self::Storage(error)
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct RexOrigin {
    pub host: String,
    pub session: String,
    pub pane: String,
}

impl RexOrigin {
    fn fields(&self) -> [&str; 3] {
        [&self.host, &self.session, &self.pane]
    }
}

#[derive(Debug, PartialEq, Eq)]
pub struct Turn {
    pub prompt: String,
    pub reply: String,
}

/// One owner per journal on a local Mac or Linux filesystem.
/// Views keep their own replay cursors; only the owner calls the adapter.
pub struct Session<A> {
    agent: A,
    journal: File,
    origin: RexOrigin,
    acp_id: String,
    turns: Vec<Turn>,
    unresolved: bool,
}

const FORMAT: &str = "rat-proof-1";

impl<A: Acp> Session<A> {
    /// This is the only creation path. Reserve the journal before asking the agent.
    pub fn create(path: &Path, origin: RexOrigin, mut agent: A) -> Result<Self, Failure> {
        if origin.fields().iter().any(|id| id.is_empty() || id.contains('\0')) {
            return Err(Failure::InvalidField);
        }
        let mut journal = OpenOptions::new()
            .append(true)
            .create_new(true)
            .mode(0o600)
            .open(path)?;
        journal.try_lock().map_err(io::Error::from)?;
        let acp_id = agent.new_session()?;
        if acp_id.is_empty() {
            return Err(Failure::InvalidField);
        }
        let [host, session, pane] = origin.fields();
        append(&mut journal, &[FORMAT, host, session, pane, &acp_id])?;
        Ok(Self {
            agent,
            journal,
            origin,
            acp_id,
            turns: Vec::new(),
            unresolved: false,
        })
    }

    pub fn reopen(path: &Path, origin: RexOrigin, mut agent: A) -> Result<Self, Failure> {
        let mut journal = OpenOptions::new().read(true).append(true).open(path)?;
        journal.try_lock().map_err(io::Error::from)?;
        let mut bytes = String::new();
        journal.read_to_string(&mut bytes)?;
        let mut fields = bytes
            .strip_suffix('\0')
            .ok_or(Failure::InvalidJournal)?
            .split('\0');
        if fields.next() != Some(FORMAT) {
            return Err(Failure::InvalidJournal);
        }
        for expected in origin.fields() {
            if expected.is_empty() || fields.next() != Some(expected) {
                return Err(Failure::BindingMismatch);
            }
        }
        let acp_id = fields
            .next()
            .filter(|id| !id.is_empty())
            .ok_or(Failure::InvalidJournal)?
            .to_owned();
        let mut turns = Vec::new();
        while let Some(prompt) = fields.next() {
            let reply = fields.next().ok_or(Failure::UnresolvedTurn)?;
            turns.push(Turn {
                prompt: prompt.to_owned(),
                reply: reply.to_owned(),
            });
        }
        agent.restore_exact(&acp_id)?;
        Ok(Self {
            agent,
            journal,
            origin,
            acp_id,
            turns,
            unresolved: false,
        })
    }

    pub fn binding(&self) -> (&RexOrigin, &str) {
        (&self.origin, &self.acp_id)
    }

    pub fn replay(&self, cursor: usize) -> Option<&[Turn]> {
        self.turns.get(cursor..)
    }

    /// An interrupted or failed submission leaves a durable pending prompt.
    pub fn submit(&mut self, prompt: &str) -> Result<(), Failure> {
        if self.unresolved {
            return Err(Failure::UnresolvedTurn);
        }
        if prompt.contains('\0') {
            return Err(Failure::InvalidField);
        }
        self.unresolved = true;
        append(&mut self.journal, &[prompt])?;
        let reply = self.agent.prompt(&self.acp_id, prompt)?;
        append(&mut self.journal, &[&reply.text])?;
        self.turns.push(Turn {
            prompt: prompt.to_owned(),
            reply: reply.text,
        });
        self.unresolved = false;
        if reply.cancelled {
            Err(Failure::Cancelled)
        } else {
            Ok(())
        }
    }
}

fn append(file: &mut File, fields: &[&str]) -> Result<(), Failure> {
    if fields.iter().any(|field| field.contains('\0')) {
        return Err(Failure::InvalidField);
    }
    let record = fields.join("\0") + "\0";
    file.write_all(record.as_bytes())?;
    file.sync_data()?;
    Ok(())
}

#[cfg(test)]
mod tests;
