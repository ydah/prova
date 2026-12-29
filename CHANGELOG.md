# Changelog

## v0.2.0 - 2026-12-29

### Upgrade from v0.1.0

These changes can make a test fail that passed before, or change a screenshot.

- Add `chunky_png` to your Gemfile if your tests use it. Prova no longer installs it
- With rspec-rails 8, browser specs reset `Current` and the enqueued jobs for each test, as other Rails specs do
- Fail the test when a Stimulus controller raises in `connect`, `disconnect` or an action, also if the app has its own error handler
- Fail the test when a Turbo Stream raises, such as for an unknown action. Turbo only logs the error
- Fail the test when a `page.route`, `page.on`, WebSocket, worker or CDP session handler or an `expect_request` predicate raises, for example in an expectation, instead of only printing the error or waiting forever. A handler that only failed silently before, such as one that reads the body of a redirect, now fails the test
- Fail `not_to match_screenshot` if there is no baseline yet, instead of passing
- Raise an error for an option that `mount` does not use, such as `mount("<p>text</p>", navigat: true)`, or for `layout` without `navigate: true`
- Fail a test that calls `within` with a block. RSpec ignored the block, and the test passed without the expectations in it
- Mount a preview without its layout, whose scripts ran again and whose text became part of the component. Tests that relied on that layout, including screenshots, can change
- Match `\A`, `\z`, `\Z`, `\h` and extended regexps as Ruby does. The browser read them as JavaScript, so `not_to have_text(/\AError/)` always passed. A regexp that JavaScript cannot express, such as `/[[:alpha:]]/`, raises an error
- Keep the `i` of a regexp in `have_title`, `have_class`, `have_id`, `have_value`, `have_values` and `have_css`. `not_to have_class(/error/i)` passed with the class `Error`
- Match `\b`, `\u{2713}` and emoji in a regexp as Ruby does. `not_to have_text(/\bエラー\b/)` always passed
- Find elements by a regexp with a quote or slash, such as `filter(hasText: /Bob's/).get_by_role("button")` or `get_by_title(%r{a/b})`, which raised a syntax error
- Raise an error for a misspelled tag in `be_accessible(tags: ["wcag2a", "wcag2x"])`, which was ignored
- Raise an error for `get_by_text(5)` and `filter(hasText: 5)`, which searched for the text `5i`, for `have_attribute("href", nil)`, which accepted any value, for `have_values("red")`, and for a block given to `mount` with HTML or to `mount_preview`, which never ran
- Run the `teardown` blocks of a Minitest test before the page is reset. Before, `teardown { expect_element(page.locator(".error")).to_have_count(0) }` always passed, and what a block mounted or stored reached the next test

### Added

- Support Devise and Warden: `sign_in` and `login_as` work, and components can call `current_user`
- Add `cookies`, so that `sign_in_as` from the Rails authentication generator works in browser tests
- Add `be_accessible` and `to_be_accessible` to check components or the whole page with axe-core. They raise an error if the element is hidden or no rule runs
- Add `perform_enqueued_jobs` and the other Active Job helpers to browser tests, and name the jobs that did not run when a test fails
- Receive server-sent events from an `ActionController::Live` action, which Rails holds back in tests until the action ends
- Add `context_options` for locale, time zone, color scheme and other browser context settings
- Add `config.ignore_js_errors` to skip the errors of a script that you cannot change, such as one from another site
- Combine element matchers with `and` and `or` in RSpec
- Accept `navigate` and `layout` in `mount_preview`
- Support `with_request_url`, `with_controller_class` and `with_variant` in an app without ViewComponent
- Pass instance variables to a view with `mount(template: "todos/index", assigns: { todos: Todo.all })`
- Pass `content_for` of a view or component to the layout with `navigate: true`
- Add `PROVA_SERVER_HOST` and `config.server_host` for a browser in another container
- Work with the Action Cable of Rails 8.2, which is not released yet

### Screenshots

- Wait for the images in the element to load before taking a screenshot, also with `loading="lazy"` and in open shadow roots
- Compare screenshots in the browser. A long page that differs took seconds, and Prova no longer needs ChunkyPNG
- Take one image instead of two if a screenshot matches its baseline
- Accept `max_diff_pixels` and Playwright capture options such as `mask` in screenshot assertions
- Save a diff image and count changed pixels when a screenshot differs
- Show which pixels keep changing if a screenshot does not stabilize, instead of a Playwright timeout of a few milliseconds
- Save a copy of a new screenshot baseline under `tmp/prova`, to download it from CI
- Save the actual image and the diff of a screenshot in the same directories as its baseline, so that files with the same name do not overwrite them
- Add `not_to_match_screenshot` for Minitest, and accept another expectation after `to_match_screenshot` and `to_be_accessible`

### Failures

- Show the first errors in the browser console when a test fails. In Chromium and WebKit, they include requests that got a 404
- Say when a test fails if a Turbo Stream found no element to change, such as for a wrong `target`. Turbo ignores it without an error
- Name the exception behind a 4xx response, such as `ActiveRecord::RecordNotFound`, when a test fails
- Show the source file and line of a JavaScript error in a bundle that has a source map, such as one from esbuild
- Show the file and line of an error in a Stimulus controller on WebKit too
- Include stack traces in JavaScript errors and report errors from popups
- Show the test instead of a line in Prova when a JavaScript error fails it
- Leave the lines of the Playwright client, Rack and Puma out of RSpec backtraces, so that the line of the test or the app is easy to find. `rspec -b` shows them
- Save the open shadow roots of web components in `dom.html` when a test fails
- Save the browser console as `console.log` when a test fails, with the file and line behind each message
- Remove the screenshots and other files of a failure when the same test runs again, so that `tmp/prova` does not show failures that are fixed
- Keep the artifacts of failing tests that have the same description, such as those of a shared group
- Keep the artifacts of failing RSpec examples without a description, such as `it { is_expected.to have_text("1") }`
- Skip failure artifacts for skipped Minitest tests
- Say when Action Cable refused the connection or a subscription, or a page refresh brought back the mounted component, in a test that fails
- Say why stimulus-loading could not load a controller
- Name the style sheets, scripts and imported modules that the page does not load, such as those on an `asset_host`
- Warn when a Turbo Frame in a mounted component does not load
- Warn when the page does not load an image of the app, unless the component replaces it
- Warn once per run when `window.Stimulus` is missing
- Warn when Turbo drops the response to a form because `config.layout` has other `data-turbo-track` tags
- Warn about a component mounted outside of a test, such as in `before(:all)`
- Warn when `pause` does nothing because `HEADED=1` is missing
- Accept `HEADED=true` and `PROVA_UPDATE_SCREENSHOTS=true`, which Prova ignored
- Use the default for an environment variable that is empty, such as `PROVA_WS_ENDPOINT` on CI
- Say in a failure that a script of the component waits for `DOMContentLoaded` or `turbo:load`, which needs `navigate: true`
- Say in a failure when the component rendered nothing, such as if `render?` returns false
- Explain which object a matcher checks, for example after `expect(page).to have_text("Hello")`
- Name the replacement when a test calls a method of Capybara, such as `click_on`, `select` or `have_content`
- Show how to write an expectation when a Minitest test uses the names of RSpec, such as `expect(root)` or `expect_element(root).have_text`
- Explain `have_css(".note")`, which compares a CSS property and does not find an element
- Warn when `mount` gets the path of a template as HTML, such as `mount("todos/index")`, and explain a component class without `.new`
- Say how to order the lines in `rails_helper.rb` when a browser spec fails because Capybara replaces methods such as `page`
- Name the setting to change when `ApplicationController` cannot render views, such as in an API-only app
- Name the command to run if the npm package, the browser or Node.js is missing, and warn if the npm package has another version than the Ruby client expects
- Explain why the harness does not load if the layout raises an error, such as for an asset that is not built, if `config.hosts` or `config.force_ssl` blocks it, if the app redirects it, or if Rails started without Prova
- Print all messages in English

### Errors that fail the test

- Report errors raised in Action Cable connections and channels
- Report an error in a response that the app streams, also with `ActionController::Live`
- Report a JavaScript error on WebKit if the test before it had the same one, instead of passing
- Report `ScriptError` exceptions such as `NotImplementedError` from the server
- Wait up to `settle_timeout` after a test for handlers that are still running

### Isolation between tests

- Send each request of a test to the app. The browser could answer it with what an action with `expires_in` or `stale?` rendered in an earlier test, so a test passed although the action was broken
- Clear the storage after the components leave the page, so that what a controller saves in `disconnect` does not reach the next test
- Load the page again after a test that fills in or focuses a field in the layout, or scrolls it
- Close a window that is still opening when a test ends, such as after a click on a link with `target="_blank"`. The next test got its cookies and JavaScript errors
- Raise an error when Minitest runs browser tests in threads, which shared one page
- Stop viewport, route, clock, media and other page settings from reaching the next test
- Clear storage after a test that closes its page or leaves the application
- Release held keys and mouse buttons, and clear IndexedDB, caches, service workers and WebSockets after each test
- Close popups after each test
- Discard changes to the title, `<html>`, `<body>` and elements outside `#prova-root` after each test
- Load the page again after a test that leaves a timer or an animation running, so that it does not change the component of the next test
- Move the mouse out of the page after each test, so that a component does not start with `:hover` where the last test clicked
- Load the page again after a component changes the attributes of `#prova-root`, such as `inert` or `class`
- Load the page again after a test adds an element next to `<body>`, as Turbo does with HTML in a stream response
- Load the page again after a test with `isolation: :test` or `:context`, so that its state does not reach a test without it
- Wait for Action Cable channels to unsubscribe before a test ends
- Load the page again after a test that mounts a component with a `<script>`. One that declares a `const`, a class or a custom element failed from the second test on
- Wait after `mount` until the page has also read the body of a response
- Load the page again after a test that ends during a request, because its callback can still navigate
- Let code that waits for a response, `requestAnimationFrame`, `requestIdleCallback`, `setTimeout` without a delay or `document.startViewTransition` finish before the component goes away. A test that ended right after a click failed with an error such as `Cannot set properties of null`
- Leave the full screen, and end a view transition, before the next test
- Keep the sign-in of a test if the browser did not start in the test before it
- Warn about a Turbo Frame that got an error page of Rails. Turbo replaces the component with that page, and Prova did not say why
- Notice that Turbo is about to load another page when a test ends. In WebKit, that page could replace the component of the next test
- Stop a navigation started at the end of a test, or a request that Prova interrupts, from failing it or the next one

### Speed

- Keep the browser page after a test that uses Turbo Streams, `page.on` or `page.once`, or changes the viewport or emulated media, so that the next test starts sooner
- Keep the browser page after a test that submits a form or visits another page, so that the next test starts sooner
- Load Playwright and Puma only for browser tests
- Render the harness while the browser starts, so that the first mount is ready sooner
- Open another browser context after every 100 page loads in Chromium, which gets slower at preparing a new page. A run of 600 test files takes one to two seconds less
- Stop a browser that does not close within half a second after the last test. On a busy computer, Chromium sometimes took 10 seconds

### Watch mode

- Watch only the given files or directories, such as `prova watch spec/browser/todos`
- Match an edit of `product_component` with `product_spec.rb` in watch mode too, instead of running everything
- Rerun browser tests in watch mode after edits to helpers, factories and fixtures in `spec` and `test`
- Rerun once for file changes saved during a watch run, and fix its line breaks in a terminal
- Report a test process that dies during a watch run, instead of waiting without a message
- Restart the watcher when `BUNDLE_PATH` or `BUNDLE_GEMFILE` is set in the environment, instead of exiting
- Wait for the tests in watch mode if Ctrl-C arrives just after they start
- Fix a test process that never ends in watch mode if it starts while Listen reads a directory
- Leave the keyboard to `binding.irb` and other debuggers during a run in watch mode
- Run parallel Minitest tests once in watch mode, without an error from each worker
- Run a failing test of a shared module, or a file that did not load, again with `f` in watch mode
- Restart the watcher after an edit to a class that the app loads at boot, instead of testing the old code

### Fixed

- Do not fail a test on WebKit for `ResizeObserver loop completed with undelivered notifications`, which Chromium and Firefox do not report
- Answer a request with an image or another binary file in `page.route`, such as `route.fulfill(path: "a.png")`, which raised an error. This needs playwright-ruby-client 1.65.2
- Save the screenshot, trace and other files of a failure in an RSpec example with `:aggregate_failures`
- Mount components in a group that defines `let(:page)`
- Keep showing warnings after two requests read their first session at once. Rails 8.1 and earlier could turn them off until the process ended
- Ignore `node_modules` with `prova:install` if the app does not yet
- Run the JavaScript of the app and of components if the app has a content security policy with nonces
- Delete a cookie that the app expires while a component renders, instead of making it empty
- Point `_url` helpers in mounted components at the test server
- Keep `<tr>`, `<td>` and other table tags of a component that is only a part of a table
- Attach declarative shadow roots (`<template shadowrootmode>`) when a component mounts, instead of showing nothing
- Focus the `autofocus` field on every mount. The browser only did so for the first mount on a page, so the result depended on the order of the tests
- Wait for Turbo Stream subscriptions after mounting
- Apply Turbo Streams before `render_turbo_stream` returns
- Keep the component on the page when Turbo visits the page again, such as after a click on `<a href="#tab">`, and when the page reloads or the browser goes back to it
- Copy the asset tags of the application layout with `prova:install --layout`. Turbo dropped form responses and visits, because the tags in the generated layout were different
- Mount again after a test that replaces the document or visits another page
- Begin a Minitest test before its `setup` blocks, so that their handlers, settings and mounted components belong to it
- Accept the value of an attribute as the second argument of `to_have_attribute` in Minitest, as in RSpec
- Accept values such as arrays in `be_empty` and other predicate matchers in browser tests, instead of raising `NoMethodError`
- Answer requests in full instead of with `304 Not Modified` when Firefox cached the response in an earlier test
- Start another browser if the previous one exits, instead of failing every remaining test
- Dismiss a dialog that opens after its listener is gone, or that the test did not answer, instead of waiting forever
- Open another page after a test whose page stops responding, for example in an endless loop, instead of waiting forever
- Connect to the browser again after a test whose handler blocks the connection, which takes about 12 seconds, instead of waiting forever
- Fix refused connections on macOS in processes forked after the browser started

## v0.1.0 - 2026-12-19

- Initial release
