# Rat screenshots

These captures use fictional conversations from deterministic ACP fixtures in disposable Rex sessions.

## Standalone macOS conversation

A debug capture driver exercised Rat’s native conversation view against one owner. The captured stages show streamed text, permission choices, cancellation and reattachment. The fixture recorded one agent spawn and one ACP session creation.

### New ACP conversation

![New ACP conversation](native-new.png)

### First streamed text with Stop available

![First streamed text with Stop available](native-streaming-first.png)

### More text arriving in the same turn

![More text arriving in the same turn](native-streaming-next.png)

### Permission card offering Reject once and Allow once

![Permission card offering Reject once and Allow once](native-approval.png)

### Approval card on a second request

![Approval card on a second request](native-second-approval.png)

### Cancellation requested while a tool is pending

![Cancellation requested while a tool is pending](native-stop-pending.png)

### Transcript after the agent confirms Stop

![Transcript after the agent confirms Stop](native-stopped.png)

### Reopened conversation with the same durable transcript

![Reopened conversation with the same durable transcript](native-reattached.png)

## KittyBrowser completed-turn view

The read-only page after a confirmed prompt sent from another terminal block in the same Rex session. The command-like characters in the transcript are literal fixture text.

![Completed turn in the KittyBrowser transcript](kittybrowser-completed-turn.png)


## Interactive HTML viewport in Rex

KittyBrowser captured these full browser viewports from the authenticated HTML presenter in a disposable Rex pane. The images show the viewport rather than the surrounding Rex window.

![Live streaming with a tool approval and Stop](html-permission.png)

![The result of rejecting a tool request](html-denied.png)

![The transcript after confirmed cancellation](html-stopped.png)

![The same history after reopening the HTML view](html-resumed.png)
