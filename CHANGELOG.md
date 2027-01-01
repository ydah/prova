# Changelog

## Unreleased

- Scripts of a component run in the order of a page. One that uses a library from a `<script src>` before it failed, because it did not wait for the file
- `mount` waits for the style sheets and script files of a component, as the browser does for a page. A click could come before the script, and `be_accessible` before the colors
- A failing test tells if `mount` left out scripts or styles that the component gave to `content_for`, which need `navigate: true`
- `bin/prova watch` restarts if a Ruby file in `app/` is new or gone. A test for a new component failed with a `NameError`
- `bin/prova watch` waits for a fix if the application does not start, such as after a mistake in `config/`. It quit before
- `bin/prova watch` prints its messages at once if its output is not a terminal, such as with foreman
- After an update, tests do not use a browser that `bin/prova browser start` started before. They failed with `Unexpected response code: 428`. A server at `PROVA_WS_ENDPOINT` with another version of Playwright is named in the error
- `bin/prova` prints its errors without a backtrace
- `match_screenshot` waits for the end of an animation on a canvas, such as that of a chart. In Firefox, it could take the image just before

## v0.4.1 - 2026-12-30

- `mount_preview` takes previews that inherit from `Lookbook::Preview`, such as those of Phlex components and partials
- A script or style sheet of a component that does not load is named in its own test. The warning came with the next test or not at all
- In Firefox, a test could start with a window of another size than `config.viewport`, after a test that used the full screen or on a slow computer
- A component does not fail its test because its code looks for an element after the test, such as in a timer, an observer or a worker
- `window.name` does not reach the next test

## v0.4.0 - 2026-12-30

- A test fails if the app makes a request that WebMock does not allow, or calls a mock in a way that it does not expect. It passed if only the server noticed
- `render_turbo_stream` takes a view, such as `template: "todos/create"`, and fails if there is no `<turbo-stream>`
- `mount_preview` fails if `params` has a name that the preview does not take
- `cookies[:name] =` fails if it gets a hash with options, whose text became the value
- Timeouts in the configuration and in expectations can be durations, such as `5.seconds`
- `with_variant` takes a string, such as `with_variant("phone")`, which rendered the view without the variant
- `mount` gives its block to a partial, as in `mount(partial: "shared/card") { "Body" }`
- `bin/prova` and `prova:install --layout` work in a Rails engine with its app in `test/dummy` or `spec/dummy`

## v0.3.1 - 2026-12-29

- Use a layout written in Phlex with `config.layout = -> { AppLayout }`
- An app gets advice on the layout if it has no `layouts/application` or if that layout fails, such as without a signed-in user

## v0.3.0 - 2026-12-29

### Added

- Set browser options for one group or test with `context_options`, such as a phone with a touch screen
- A failed test names a Stimulus controller that did not connect

### Fixed

- A component stays on the page until its `requestIdleCallback` callbacks ran, also on a busy page

## v0.2.0 - 2026-12-29

### Upgrade from v0.1.0

These changes can make a test fail that passed before, or change a screenshot.

- Add `chunky_png` to your Gemfile if your tests use it. Prova no longer installs it
- With rspec-rails 8, browser specs reset `Current` and the enqueued jobs for each test, as other Rails specs do
- `mount_preview` leaves out the layout of the preview
- Regexps in matchers and locators work as in Ruby, including `\A`, `\z`, `\b`, `\h`, the `i` option and extended regexps. Some negated expectations, such as `not_to have_text(/\AError/)`, always passed. A regexp that JavaScript cannot express, such as `/[[:alpha:]]/`, raises an error
- An error in a Stimulus controller, a Turbo Stream, an Action Cable channel or a streamed response fails the test
- An error in a handler, such as a failed expectation in `page.route` or `page.on`, fails the test
- `not_to match_screenshot` fails if there is no baseline yet
- A test that calls `within` with a block fails. RSpec ignored the block and the expectations in it
- Arguments that had no effect or a wrong one raise an error, such as an unknown option of `mount`, `layout` without `navigate: true`, a misspelled tag in `be_accessible`, `get_by_text(5)` and `have_attribute("href", nil)`
- The `teardown` blocks of a Minitest test run before the page is reset, and the test begins before its `setup` blocks

### Added

- Sign in with Devise, Warden or the Rails authentication generator, and set `cookies` in tests
- Check accessibility with `be_accessible` and `to_be_accessible`, which use axe-core
- Use `perform_enqueued_jobs` and the other Active Job helpers in browser tests
- Receive server-sent events from `ActionController::Live`
- Set the locale, time zone, color scheme and other browser settings with `config.context_options`
- Skip the errors of a script that you cannot change with `config.ignore_js_errors`
- Use a browser in another container with `PROVA_SERVER_HOST` or `config.server_host`
- Combine element matchers with `and` and `or` in RSpec
- Pass `navigate` and `layout` to `mount_preview`, and instance variables to a view with `mount(template: "todos/index", assigns: { todos: Todo.all })`
- Use `with_request_url`, `with_controller_class` and `with_variant` without ViewComponent
- Pass `content_for` of a view or component to the layout with `navigate: true`
- Pass `max_diff_pixels` and capture options such as `mask` to screenshot assertions, and use `not_to_match_screenshot` in Minitest
- Save a diff image when a screenshot differs, and a copy of a new baseline under `tmp/prova`
- Watch only some files or directories, such as `prova watch spec/browser/todos`

### Changed

- Screenshots wait for the images in the element to load
- A failed test also shows the first errors in the browser console, the exception behind a 4xx response, the jobs that did not run, a refused Action Cable connection or subscription, and a Turbo Stream that found no element to change. It saves the browser console as `console.log`
- JavaScript errors show a stack trace and, with a source map, the source file and line
- RSpec backtraces leave out the lines of the Playwright client, Rack and Puma. `rspec -b` shows them
- Prova warns about a Turbo Frame, style sheet, script, imported module or image of the app that does not load
- Common mistakes get an explanation, such as a missing browser or npm package, a layout that raises an error, a script that waits for `DOMContentLoaded`, or a method of Capybara
- Watch mode also reruns tests after edits to helpers, factories and fixtures, and matches `product_component` with `product_spec.rb`

### Fixed

- Storage, cookies, settings, routes, timers, popups, fields and scroll positions in the layout, and cached responses no longer reach the next test
- A test that ends right after a click, during a request or during a Turbo visit no longer fails or affects the next one
- A component with a `<script>` that declares a `const`, a class or a custom element no longer fails from the second test on
- `mount` waits for Turbo Stream subscriptions, and `render_turbo_stream` returns after Turbo applied the stream
- `mount` keeps table tags such as `<tr>`, attaches declarative shadow roots, and focuses the `autofocus` field every time
- The component stays on the page when the page reloads or Turbo visits it again
- Scripts run in an app that has a content security policy with nonces
- `_url` helpers in mounted components point at the test server
- `prova:install --layout` copies the asset tags of the application layout, so that Turbo no longer drops form responses
- `prova:install` ignores `node_modules`
- `page.route` can answer with an image or another binary file
- `let(:page)`, predicate matchers such as `be_empty` for other objects, and `:aggregate_failures` work in browser specs
- `to_have_attribute` accepts the value as its second argument in Minitest
- Failures with the same or no description keep separate artifacts
- On WebKit, a JavaScript error also fails the test if the test before it had the same one, and `ResizeObserver loop completed with undelivered notifications` no longer does
- A dialog without an answer, an endless loop on the page or a browser that exits no longer stops the remaining tests
- Tests in processes that fork after the browser started can connect to it on macOS
- Empty environment variables use the default, and `HEADED=true` and `PROVA_UPDATE_SCREENSHOTS=true` work
- Watch mode no longer hangs, runs parallel Minitest tests more than once, or takes the keyboard from a debugger such as `binding.irb`

## v0.1.0 - 2026-12-19

- Initial release
