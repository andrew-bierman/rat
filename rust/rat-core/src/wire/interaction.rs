use std::{
    collections::{HashSet, VecDeque},
    sync::{Arc, Mutex},
    time::{SystemTime, UNIX_EPOCH},
};

use agent_client_protocol::{
    v1::{
        schema::{
            CancelNotification, ContentBlock, RequestPermissionOutcome, RequestPermissionRequest,
            RequestPermissionResponse, SelectedPermissionOutcome, SessionId, SessionNotification,
            SessionUpdate, StopReason,
        },
        ConnectionTo, Responder,
    },
    Agent,
};
use serde_json::{json, Value};

type PermissionResponder = Responder<RequestPermissionResponse>;
const MAX_EVENTS: usize = 128;
const MAX_EVENT_BYTES: usize = 64 * 1024;

#[derive(Clone)]
pub struct Interaction(Arc<Mutex<State>>);

struct State {
    generation: String,
    sequence: u64,
    turn: Option<Turn>,
}

struct Turn {
    id: String,
    session: SessionId,
    connection: Option<ConnectionTo<Agent>>,
    stopping: bool,
    stop_reason: Option<StopReason>,
    error: Option<&'static str>,
    events: VecDeque<Value>,
    cursor: usize,
    reply: String,
    permissions: Vec<Permission>,
    next_permission: u64,
}

struct Permission {
    id: u64,
    request: RequestPermissionRequest,
    reply: PermissionResponder,
}

impl Default for Interaction {
    fn default() -> Self {
        let epoch = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap_or_default();
        Self(Arc::new(Mutex::new(State {
            generation: format!("{}-{}", std::process::id(), epoch.as_nanos()),
            sequence: 0,
            turn: None,
        })))
    }
}

impl Interaction {
    pub(super) fn begin(&self, session: SessionId, connection: ConnectionTo<Agent>) {
        let mut state = self.0.lock().unwrap();
        state.sequence += 1;
        state.turn = Some(Turn {
            id: format!("{}-{}", state.generation, state.sequence),
            session,
            connection: Some(connection),
            stopping: false,
            stop_reason: None,
            error: None,
            events: VecDeque::new(),
            cursor: 0,
            reply: String::new(),
            permissions: Vec::new(),
            next_permission: 0,
        });
    }

    pub(super) fn update(&self, notification: SessionNotification) {
        let mut state = self.0.lock().unwrap();
        let Some(turn) = state
            .turn
            .as_mut()
            .filter(|turn| turn.connection.is_some() && turn.session == notification.session_id)
        else {
            return;
        };
        let event = match notification.update {
            SessionUpdate::AgentMessageChunk(chunk) => {
                let ContentBlock::Text(text) = chunk.content else {
                    return;
                };
                turn.reply.push_str(&text.text);
                json!({"kind":"assistant_text", "text":text.text})
            }
            SessionUpdate::ToolCall(call) => json!({
                "kind":"tool_call", "tool_call_id":call.tool_call_id, "title":call.title,
                "status":call.status,
            }),
            SessionUpdate::ToolCallUpdate(call) => json!({
                "kind":"tool_call_update", "tool_call_id":call.tool_call_id,
                "title":call.fields.title, "status":call.fields.status,
            }),
            _ => return,
        };
        turn.cursor += 1;
        if event.to_string().len() > MAX_EVENT_BYTES {
            turn.events.clear();
            return;
        }
        if turn.events.len() == MAX_EVENTS {
            turn.events.pop_front();
        }
        turn.events.push_back(event);
    }

    pub(super) fn ask(
        &self,
        request: RequestPermissionRequest,
        reply: PermissionResponder,
    ) -> agent_client_protocol::Result<()> {
        let mut state = self.0.lock().unwrap();
        let Some(turn) = state.turn.as_mut().filter(|turn| {
            turn.connection.is_some() && !turn.stopping && turn.session == request.session_id
        }) else {
            return cancel_permission(reply);
        };
        turn.prune_permissions();
        let mut option_ids = HashSet::new();
        if turn.permissions.len() >= 8
            || request.options.is_empty()
            || serde_json::to_vec(&request)?.len() > MAX_EVENT_BYTES
            || request.options.iter().any(|option| {
                option.option_id.0.is_empty() || !option_ids.insert(&option.option_id)
            })
        {
            return cancel_permission(reply);
        }
        // Hold the typed responder without blocking the SDK's dispatch loop.
        turn.next_permission += 1;
        turn.permissions.push(Permission {
            id: turn.next_permission,
            request,
            reply,
        });
        Ok(())
    }

    pub fn snapshot(&self, turn_id: Option<&str>, cursor: usize) -> Result<Value, &'static str> {
        let mut state = self.0.lock().unwrap();
        let Some(turn) = &mut state.turn else {
            return if turn_id.is_none() && cursor == 0 {
                Ok(json!({"turn":null}))
            } else {
                Err("Unknown live turn")
            };
        };
        if turn_id.is_some_and(|id| id != turn.id) || (turn_id.is_none() && cursor != 0) {
            return Err("Unknown live turn");
        }
        if cursor > turn.cursor {
            return Err("Cursor beyond the live turn");
        }
        turn.prune_permissions();
        let base = turn.cursor - turn.events.len();
        let events: Vec<_> = turn
            .events
            .iter()
            .skip(cursor.saturating_sub(base))
            .collect();
        let permissions: Vec<_> = turn.permissions.iter().map(|permission| {
            let request = &permission.request;
            json!({
                "permission_id":permission.id, "tool_call":request.tool_call, "options":request.options,
            })
        }).collect();
        Ok(json!({"turn":{
            "id":turn.id, "active":turn.connection.is_some(), "stopping":turn.stopping,
            "stop_reason":turn.stop_reason, "error":turn.error,
            "cursor":turn.cursor, "dropped":cursor < base, "events":events, "permissions":permissions,
        }}))
    }

    pub fn select(
        &self,
        turn_id: &str,
        permission_id: u64,
        option_id: &str,
    ) -> Result<(), &'static str> {
        let mut state = self.0.lock().unwrap();
        let turn = state.active(turn_id)?;
        turn.prune_permissions();
        let index = turn
            .permissions
            .iter()
            .position(|permission| permission.id == permission_id)
            .ok_or("Unknown pending permission")?;
        let option = turn.permissions[index]
            .request
            .options
            .iter()
            .find(|option| option.option_id.0.as_ref() == option_id)
            .ok_or("Unknown permission option")?
            .option_id
            .clone();
        turn.permissions
            .remove(index)
            .reply
            .respond(RequestPermissionResponse::new(
                RequestPermissionOutcome::Selected(SelectedPermissionOutcome::new(option)),
            ))
            .map_err(|_| "Could not send permission selection")
    }

    pub fn stop(&self, turn_id: &str) -> Result<(), &'static str> {
        let mut state = self.0.lock().unwrap();
        let turn = state.active(turn_id)?;
        turn.connection
            .as_ref()
            .unwrap()
            .send_notification(CancelNotification::new(turn.session.clone()))
            .map_err(|_| "Could not queue ACP session/cancel")?;
        turn.stopping = true;
        turn.cancel_permissions();
        Ok(())
    }

    pub(super) fn finish(
        &self,
        reason: Option<StopReason>,
        error: Option<&'static str>,
    ) -> Option<String> {
        let mut state = self.0.lock().unwrap();
        let turn = state.turn.as_mut()?;
        if turn.connection.take().is_none() {
            return None;
        }
        turn.cancel_permissions();
        turn.stopping = false;
        turn.stop_reason = reason;
        turn.error = error;
        let text = std::mem::take(&mut turn.reply);
        error.is_none().then_some(text)
    }
}

impl State {
    fn active(&mut self, id: &str) -> Result<&mut Turn, &'static str> {
        self.turn
            .as_mut()
            .filter(|turn| turn.id == id && turn.connection.is_some() && !turn.stopping)
            .ok_or("No matching active turn")
    }
}

impl Turn {
    fn prune_permissions(&mut self) {
        for permission in self.permissions.extract_if(.., |permission| {
            permission.reply.cancellation().is_cancelled()
        }) {
            let _ = cancel_permission(permission.reply);
        }
    }

    fn cancel_permissions(&mut self) {
        for permission in self.permissions.drain(..) {
            let _ = cancel_permission(permission.reply);
        }
    }
}

fn cancel_permission(reply: PermissionResponder) -> agent_client_protocol::Result<()> {
    reply.respond(RequestPermissionResponse::new(
        RequestPermissionOutcome::Cancelled,
    ))
}
