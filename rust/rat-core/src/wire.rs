//! Stable ACP v1 over one SDK-owned stdio child per journal owner.
mod interaction;
pub use interaction::Interaction;
use std::{
    path::PathBuf,
    sync::mpsc::{self, SyncSender},
    thread::{self, JoinHandle},
    time::Duration,
};

use agent_client_protocol::{
    schema::ProtocolVersion,
    v1::{
        schema::{
            InitializeRequest, LoadSessionRequest, NewSessionRequest, PromptRequest,
            RequestPermissionRequest, ResumeSessionRequest, SessionId, SessionNotification,
            StopReason,
        },
        ConnectionTo,
    },
    AcpAgent, AcpAgentConfig, Agent, Client,
};
use futures::{
    channel::mpsc::{unbounded, UnboundedSender},
    executor::block_on,
    future::{AbortHandle, Abortable},
    StreamExt,
};

use crate::{Acp, Failure, PromptReply};

const REQUEST_TIMEOUT: Duration = Duration::from_secs(10);
const TURN_TIMEOUT: Duration = Duration::from_secs(120);

enum Open {
    New,
    Restore(String),
}

struct Prompt {
    session: String,
    text: String,
    reply: SyncSender<Result<PromptReply, Failure>>,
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
    interaction: Interaction,
}

impl StdioAcp {
    pub fn new(config: AcpAgentConfig, cwd: PathBuf) -> Self {
        Self {
            launch: Some((config, cwd)),
            worker: None,
            interaction: Interaction::default(),
        }
    }

    pub fn interaction(&self) -> Interaction {
        self.interaction.clone()
    }

    fn open(&mut self, open: Open) -> Result<String, Failure> {
        let (config, cwd) = self.launch.take().ok_or(Failure::AgentFailed)?;
        if !cwd.is_absolute() {
            return Err(Failure::AgentFailed);
        }
        let (prompts, mut requests) = unbounded::<Prompt>();
        let (setup_tx, setup_rx) = mpsc::sync_channel(1);
        let (abort, registration) = AbortHandle::new_pair();
        let interaction = self.interaction.clone();
        let updates = interaction.clone();
        let permissions = interaction.clone();
        let thread = thread::Builder::new()
            .name("rat-acp-stdio".into())
            .spawn(move || {
                let client = Client
                    .v1()
                    .on_receive_notification(
                        move |notification: SessionNotification, _| {
                            updates.update(notification);
                            async { Ok(()) }
                        },
                        agent_client_protocol::on_receive_notification!(),
                    )
                    .on_receive_request(
                        move |request: RequestPermissionRequest, reply, _| {
                            let result = permissions.ask(request, reply);
                            async move { result }
                        },
                        agent_client_protocol::on_receive_request!(),
                    );
                let connection = client.connect_with(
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
                            Open::New => connection
                                .send_request(NewSessionRequest::new(cwd))
                                .block_task()
                                .await
                                .map(|response| response.session_id)
                                .map_err(|_| Failure::AgentFailed),
                            Open::Restore(id)
                                if init
                                    .agent_capabilities
                                    .session_capabilities
                                    .resume
                                    .is_some() =>
                            {
                                let id: SessionId = id.into();
                                connection
                                    .send_request(ResumeSessionRequest::new(id.clone(), cwd))
                                    .block_task()
                                    .await
                                    .map(|_| id)
                                    .map_err(|_| Failure::ResumeUnavailable)
                            }
                            Open::Restore(id) if init.agent_capabilities.load_session => {
                                let id: SessionId = id.into();
                                // Load history arrives before the response. With no active prompt,
                                // the notification handler ignores it and Rat replays its journal.
                                connection
                                    .send_request(LoadSessionRequest::new(id.clone(), cwd))
                                    .block_task()
                                    .await
                                    .map(|_| id)
                                    .map_err(|_| Failure::ResumeUnavailable)
                            }
                            Open::Restore(_) => Err(Failure::ResumeUnsupported),
                        };
                        let session = match session {
                            Ok(session) => session,
                            Err(error) => {
                                let _ = setup_tx.send(Err(error));
                                return Ok(());
                            }
                        };
                        if setup_tx.send(Ok(session.to_string())).is_err() {
                            return Ok(());
                        }

                        while let Some(request) = requests.next().await {
                            if request.session != session.to_string() {
                                let _ = request.reply.send(Err(Failure::AgentFailed));
                                break;
                            }
                            let prompt = connection
                                .send_request(PromptRequest::new(
                                    session.clone(),
                                    vec![request.text.into()],
                                ))
                                .block_task();
                            interaction.begin(session.clone(), connection.clone());
                            let result = match prompt.await {
                                Ok(response) => interaction
                                    .finish(Some(response.stop_reason), None)
                                    .map(|text| PromptReply {
                                        text,
                                        cancelled: response.stop_reason == StopReason::Cancelled,
                                    })
                                    .ok_or(Failure::AgentFailed),
                                Err(_) => {
                                    interaction.finish(None, Some("ACP prompt failed"));
                                    Err(Failure::AgentFailed)
                                }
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

        let worker = Worker {
            prompts,
            abort,
            thread: Some(thread),
        };
        let id = setup_rx
            .recv_timeout(REQUEST_TIMEOUT)
            .map_err(|_| Failure::AgentFailed)??;
        self.worker = Some(worker);
        Ok(id)
    }
}

impl Acp for StdioAcp {
    fn new_session(&mut self) -> Result<String, Failure> {
        self.open(Open::New)
    }

    fn restore_exact(&mut self, session: &str) -> Result<(), Failure> {
        let restored = self.open(Open::Restore(session.into()))?;
        if restored != session {
            return Err(Failure::ResumeUnavailable);
        }
        Ok(())
    }

    fn prompt(&mut self, session: &str, text: &str) -> Result<PromptReply, Failure> {
        let worker = self.worker.as_ref().ok_or(Failure::AgentFailed)?;
        let (reply, response) = mpsc::sync_channel(1);
        worker
            .prompts
            .unbounded_send(Prompt {
                session: session.into(),
                text: text.into(),
                reply,
            })
            .map_err(|_| Failure::AgentFailed)?;
        match response.recv_timeout(TURN_TIMEOUT) {
            Ok(result) => result,
            Err(_) => {
                drop(self.worker.take());
                self.interaction
                    .finish(None, Some("ACP prompt timed out or disconnected"));
                Err(Failure::AgentFailed)
            }
        }
    }
}
