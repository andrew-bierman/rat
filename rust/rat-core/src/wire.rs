//! Stable ACP v1 over one SDK-owned stdio child per journal owner.
use std::{
    path::PathBuf,
    sync::mpsc::{self, SyncSender},
    thread::{self, JoinHandle},
    time::Duration,
};

use agent_client_protocol::{
    schema::ProtocolVersion,
    v1::{schema::InitializeRequest, ConnectionTo},
    AcpAgent, AcpAgentConfig, Agent, Client,
};
use futures::{
    channel::mpsc::{unbounded, UnboundedSender},
    executor::block_on,
    future::{AbortHandle, Abortable},
    StreamExt,
};

use crate::{Acp, Failure};

const REQUEST_TIMEOUT: Duration = Duration::from_secs(10);

enum Open {
    New,
    Resume(String),
}

struct Prompt {
    session: String,
    text: String,
    reply: SyncSender<Result<String, Failure>>,
}

struct Worker {
    prompts: UnboundedSender<Prompt>,
    abort: AbortHandle,
    thread: Option<JoinHandle<()>>,
}

impl Drop for Worker {
    fn drop(&mut self) {
        self.abort.abort();
        if let Some(thread) = self.thread.take() {
            let _ = thread.join();
        }
    }
}

/// Constructing an adapter does not launch anything. Session creation or
/// reopen starts the child only after the journal owner acquires its lock.
pub struct StdioAcp {
    launch: Option<(AcpAgentConfig, PathBuf)>,
    worker: Option<Worker>,
}

impl StdioAcp {
    pub fn new(config: AcpAgentConfig, cwd: PathBuf) -> Self {
        Self {
            launch: Some((config, cwd)),
            worker: None,
        }
    }

    fn open(&mut self, open: Open) -> Result<String, Failure> {
        let (config, cwd) = self.launch.take().ok_or(Failure::AgentFailed)?;
        if !cwd.is_absolute() {
            return Err(Failure::AgentFailed);
        }
        let (prompts, mut requests) = unbounded::<Prompt>();
        let (setup_tx, setup_rx) = mpsc::sync_channel(1);
        let (abort, registration) = AbortHandle::new_pair();
        let thread = thread::Builder::new().name("rat-acp-stdio".into()).spawn(move || {
            let connection = Client.v1().connect_with(
                AcpAgent::new(config),
                async move |connection: ConnectionTo<Agent>| {
                    let init = connection
                        .send_request(InitializeRequest::new(ProtocolVersion::V1))
                        .block_task()
                        .await?;
                    if init.protocol_version != ProtocolVersion::V1 {
                        let _ = setup_tx.send(Err(Failure::AgentFailed));
                        return Ok(());
                    }
                    let session = match open {
                        Open::New => connection.build_session(&cwd).block_task().start_session()
                            .await.map(|setup| setup.session).map_err(|_| Failure::AgentFailed),
                        Open::Resume(id) if init.agent_capabilities.session_capabilities.resume.is_some() => {
                            connection.resume_session(id, &cwd).block_task().start_session()
                                .await.map(|setup| setup.session).map_err(|_| Failure::ResumeUnavailable)
                        }
                        Open::Resume(_) => Err(Failure::ResumeUnsupported),
                    };
                    let mut session = match session {
                        Ok(session) => session,
                        Err(error) => {
                            let _ = setup_tx.send(Err(error));
                            return Ok(());
                        }
                    };
                    let id = session.session_id().to_string();
                    if setup_tx.send(Ok(id.clone())).is_err() {
                        return Ok(());
                    }

                    while let Some(request) = requests.next().await {
                        let result = if request.session == id && session.send_prompt(request.text).is_ok() {
                            session.read_to_string().await.map_err(|_| Failure::AgentFailed)
                        } else {
                            Err(Failure::AgentFailed)
                        };
                        let failed = result.is_err();
                        let _ = request.reply.send(result);
                        if failed {
                            break;
                        }
                    }
                    Ok(())
                },
            );
            let _ = block_on(Abortable::new(connection, registration));
        })?;

        let worker = Worker { prompts, abort, thread: Some(thread) };
        let id = setup_rx.recv_timeout(REQUEST_TIMEOUT).map_err(|_| Failure::AgentFailed)??;
        self.worker = Some(worker);
        Ok(id)
    }
}

impl Acp for StdioAcp {
    fn new_session(&mut self) -> Result<String, Failure> {
        self.open(Open::New)
    }

    fn restore_exact(&mut self, session: &str) -> Result<(), Failure> {
        let restored = self.open(Open::Resume(session.into()))?;
        if restored != session {
            return Err(Failure::ResumeUnavailable);
        }
        Ok(())
    }

    fn prompt(&mut self, session: &str, text: &str) -> Result<String, Failure> {
        let worker = self.worker.as_ref().ok_or(Failure::AgentFailed)?;
        let (reply, response) = mpsc::sync_channel(1);
        worker.prompts.unbounded_send(Prompt {
            session: session.into(), text: text.into(), reply,
        }).map_err(|_| Failure::AgentFailed)?;
        match response.recv_timeout(REQUEST_TIMEOUT) {
            Ok(result) => result,
            Err(_) => {
                drop(self.worker.take());
                Err(Failure::AgentFailed)
            }
        }
    }
}
