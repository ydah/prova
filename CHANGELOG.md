# Changelog

## v0.2.0 - 2026-12-24

- Support Devise and Warden: `sign_in` and `login_as` work, and components can call `current_user`
- Add `cookies`, so that `sign_in_as` from the Rails authentication generator works in browser tests
- Add `be_accessible` and `to_be_accessible` to check components or the whole page with axe-core. They raise an error if the element is hidden or no rule runs
- Point `_url` helpers in mounted components at the test server
- Mount a preview without its layout, whose scripts ran again and whose text became part of the component. Tests that relied on that layout, including screenshots, can change
- Accept `navigate` and `layout` in `mount_preview`
- Keep `<tr>`, `<td>` and other table tags of a component that is only a part of a table
- Attach declarative shadow roots (`<template shadowrootmode>`) when a component mounts, instead of showing nothing
- Focus the `autofocus` field on every mount. The browser only did so for the first mount on a page, so the result depended on the order of the tests
- Move the mouse out of the page after each test, so that a component does not start with `:hover` where the last test clicked
- Load the page again after a component changes the attributes of `#prova-root`, such as `inert` or `class`
- Load the page again after a test with `isolation: :test` or `:context`, so that its state does not reach a test without it
- Wait for the tests in watch mode if Ctrl-C arrives just after they start
- Fix a test process that never ends in watch mode if it starts while Listen reads a directory
- Wait for Turbo Stream subscriptions after mounting
- Apply Turbo Streams before `render_turbo_stream` returns
- Load Playwright, Puma and ChunkyPNG only for browser tests
- Keep the browser page after a test that uses Turbo Streams, `page.on` or `page.once`, or changes the viewport or emulated media, so that the next test starts sooner
- Start another browser if the previous one exits, instead of failing every remaining test
- Warn when a Turbo Frame in a mounted component does not load
- Warn once per run when `window.Stimulus` is missing
- Fail `not_to match_screenshot` if there is no baseline yet, instead of passing
- Save a diff image and count changed pixels when a screenshot differs
- Accept `max_diff_pixels` and Playwright capture options such as `mask` in screenshot assertions
- Combine element matchers with `and` and `or` in RSpec
- Add `context_options` for locale, time zone, color scheme and other browser context settings
- Render the harness while the browser starts, so that the first mount is ready sooner
- Rerun browser tests in watch mode after edits to helpers, factories and fixtures in `spec` and `test`
- Restart the watcher when `BUNDLE_PATH` or `BUNDLE_GEMFILE` is set in the environment, instead of exiting
- Rerun once for file changes saved during a watch run, and fix its line breaks in a terminal
- Report a test process that dies during a watch run, instead of waiting without a message
- Save the browser console as `console.log` when a test fails
- Name the style sheets and scripts that the page does not load, such as those on an `asset_host`
- Explain why the harness does not load if `config.hosts` or `config.force_ssl` blocks it, if the app redirects it, or if Rails started without Prova
- Keep the artifacts of failing tests that have the same description, such as those of a shared group
- Keep the artifacts of failing RSpec examples without a description, such as `it { is_expected.to have_text("1") }`
- Save the actual image and the diff of a screenshot in the same directories as its baseline, so that files with the same name do not overwrite them
- Fail the test when a Stimulus controller raises in `connect`, `disconnect` or an action
- Include stack traces in JavaScript errors and report errors from popups
- Report errors raised in Action Cable connections and channels
- Fail the test when a `page.route`, `page.on`, WebSocket, worker or CDP session handler or an `expect_request` predicate raises, for example in an expectation, instead of only printing the error or waiting forever. A handler that only failed silently before, such as one that reads the body of a redirect, now fails the test
- Wait up to `settle_timeout` after a test for handlers that are still running
- Report `ScriptError` exceptions such as `NotImplementedError` from the server
- Stop viewport, route, clock, media and other page settings from reaching the next test
- Clear storage after a test that closes its page or leaves the application
- Dismiss a dialog that opens after its listener is gone, or that the test did not answer, instead of waiting forever
- Open another page after a test whose page stops responding, for example in an endless loop, instead of waiting forever
- Connect to the browser again after a test whose handler blocks the connection, which takes about 12 seconds, instead of waiting forever
- Accept the value of an attribute as the second argument of `to_have_attribute` in Minitest, as in RSpec
- Accept values such as arrays in `be_empty` and other predicate matchers in browser tests, instead of raising `NoMethodError`
- Answer requests in full instead of with `304 Not Modified` when Firefox cached the response in an earlier test
- Skip failure artifacts for skipped Minitest tests
- Begin a Minitest test before its `setup` blocks, so that their handlers, settings and mounted components belong to it
- Release held keys and mouse buttons, and clear IndexedDB, caches, service workers and WebSockets after each test
- Close popups after each test
- Discard changes to the title, `<html>`, `<body>` and elements outside `#prova-root` after each test
- Mount again after a test that replaces the document or visits another page
- Wait for Action Cable channels to unsubscribe before a test ends
- Stop a navigation started at the end of a test, or a request that Prova interrupts, from failing it or the next one
- Load the page again after a test that ends during a request, because its callback can still navigate
- Fix refused connections on macOS in processes forked after the browser started
- Print all messages in English

## v0.1.0 - 2026-12-19

- Initial release