# Reusing a partially prerendered React root

This prototype asks whether two requests can complete the same stored HTML without consuming each other's
postponed boundaries. It uses the Pro workspace's React DOM 19.3.1 installation. The files in this directory are
excluded from the published package.

From the repository root, after installing the workspace dependencies, run both builds of React.

```sh
node --test packages/react-on-rails-pro/scripts/ppr/shell.test.mjs
NODE_ENV=production node --test packages/react-on-rails-pro/scripts/ppr/shell.test.mjs
```

The [article example](./shell.test.mjs) renders the post immediately. Its reader name waits inside Suspense.
The fixture aborts after the pending read, outside React's render stack. This gives a deterministic cutoff for the
example. Choosing when to abort a real request is a separate decision.

1. Call `prerenderShell` with a request-independent tree, a cutoff signal and an identifier prefix unique on
   the page. A pending read needs a cutoff or the render will keep waiting. An empty shell or a render error
   rejects the operation.
2. Store the returned HTML and opaque state together on the server. Send only the HTML to the page. The
   prelude must drain before saving the state because React may allocate more IDs while flushing it.
3. Call `resumeShell` with a matching tree for each request and the same stored result. Append the returned
   web `ReadableStream` after the shell. A fully static result returns `null`. Each call parses a fresh copy of the
   state because React mutates it.

Resume forwards its third argument to React. Supply `onError` to observe a failed boundary even when React
can recover by rendering it on the client. Supply a `signal` to cancel unresolved work. A pending read can
otherwise keep the stream open indefinitely.

Only reuse a trusted result with its original build and public inputs. The caller must keep private values
out of the initial tree and must supply a separate prefix for every root. Replaying identical shell bytes twice
on one page can duplicate IDs. This experiment covers HTML only. It does not implement Flight rendering,
a Rails helper, request authorization, cache invalidation or a transport protocol.
