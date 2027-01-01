<h1 align="center">
  <a href="https://ydah.github.io/prova/"><img src="docs/prova.svg" width="92" alt=""></a><br>
  Prova
</h1>

<p align="center"><strong>Test Rails components in a real browser with RSpec or Minitest.</strong></p>

<p align="center">
  <a href="https://rubygems.org/gems/prova"><img src="https://img.shields.io/gem/v/prova?style=flat-square&amp;label=gem&amp;color=5041dc&amp;logo=rubygems&amp;logoColor=white" alt="RubyGems version"></a>
  <a href="prova.gemspec"><img src="https://img.shields.io/badge/Ruby-3.3%2B-cc342d?style=flat-square&amp;logo=ruby&amp;logoColor=white" alt="Ruby 3.3 or later"></a>
  <a href="https://github.com/ydah/prova/actions/workflows/main.yml"><img src="https://github.com/ydah/prova/actions/workflows/main.yml/badge.svg?branch=master" alt="Browser tests"></a>
</p>

<p align="center">
  <a href="https://ydah.github.io/prova/#demo">Try the counter</a> ·
  <a href="#install-in-a-rails-app">Installation</a> ·
  <a href="#rspec">RSpec</a> ·
  <a href="#minitest">Minitest</a> ·
  <a href="https://ydah.github.io/prova/reference/">Reference Guide</a>
</p>

Mount a component, click a button, and check what the user sees.

```ruby
root = mount CounterComponent.new(start: 1)
root.get_by_role("button", name: "+1").click
expect(root.get_by_role("status")).to have_text("2")
```

Prova renders the component on the test thread and returns a Playwright
locator. The browser loads your Rails app’s CSS and JavaScript, so you can
test Stimulus interactions and Turbo updates. A Turbo Frame can read records
created inside the current test transaction.

## Install in a Rails app

Use Ruby 3.3+, Rails 8, Node.js 20+ and npm. The examples use rspec-rails 8
or Minitest 6. Prova uses playwright-ruby-client 1.65.x. The generator
pins the npm package to the version the installed Ruby client expects.

Add Prova to your app's Gemfile. Let Bundler require Prova at
boot so it can register the middleware before Rails builds the test stack.

```ruby
gem "prova", group: :test
```

```sh
bundle install
bin/rails generate prova:install
npx playwright install chromium
```

The generator creates an RSpec example if `spec/rails_helper.rb` exists.
Otherwise it creates a Minitest example. Run the matching command.

```sh
bundle exec rspec spec/browser
bin/rails test test/browser
```

Use `--layout` if the application layout needs a signed-in user. This creates
`app/views/layouts/prova.html.erb` with the asset tags of your application layout,
and a test-only setting. Keep these tags the same in both layouts, because Turbo
loads the page again if tags with `data-turbo-track` differ. Use `--skip-install`
to edit `package.json` without running npm.

In a Rails engine, run the generator and `bin/prova` in the directory of the gem. They use the app in `test/dummy` or `spec/dummy`.

Importmap and Propshaft need no build step. With jsbundling-rails and
cssbundling-rails, run your app's builds before the tests, for example
`npm run build` and `npm run build:css`. Keep the asset builders running in
watch mode while editing bundled JavaScript or CSS.

With tailwindcss-rails, `bin/rails test` and `bin/rails spec` build the styles
if you run all tests. Run `bin/rails tailwindcss:build` before you run single
files or `bundle exec rspec`. With vite_rails, the first test builds the assets.
Add `build: { sourcemap: true }` to the Vite config, so that JavaScript errors
name your source files.

## RSpec

The examples below use the [counter component](spec/dummy/app/components/counter_component.html.erb)
and its [Stimulus controller](spec/dummy/app/javascript/controllers/counter_controller.js)
from Prova's test app.

The generator adds `require "prova/rspec"` to `spec/rails_helper.rb`.
Files in `spec/browser` get `type: :browser` automatically.

```ruby
require "rails_helper"

RSpec.describe CounterComponent do
  it "increments the counter" do
    root = mount described_class.new(start: 1)
    root.get_by_role("button", name: "+1").click
    expect(root.get_by_role("status")).to have_text("2")
  end
end
```

## Minitest

```ruby
require "test_helper"
require "prova/minitest"

class CounterTest < Prova::TestCase
  test "increments the counter" do
    root = mount CounterComponent.new(start: 1)
    root.get_by_role("button", name: "+1").click
    expect_element(root.get_by_role("status")).to_have_text("2")
  end
end
```

## Coming from Capybara

In these examples, `root` is the locator that `mount` returns. As in Capybara, actions and matchers wait for the element.

| Capybara | Prova |
| --- | --- |
| `click_on "Save"` | `root.get_by_role("button", name: "Save").click` |
| `fill_in "Name", with: "Alice"` | `root.get_by_label("Name").fill("Alice")` |
| `select "M", from: "Size"` | `root.get_by_label("Size").select_option(label: "M")` |
| `attach_file "Image", "a.png"` | `root.get_by_label("Image").set_input_files("a.png")` |
| `fill_in_rich_textarea with: "Hello"` | `root.locator("trix-editor").fill("Hello")` |
| `check "Agree"` | `root.get_by_label("Agree").check` |
| `find(".note")` | `root.locator(".note")` |
| `within(".card") { click_on "Delete" }` | `root.locator(".card").get_by_role("button", name: "Delete").click` |
| `accept_confirm { ... }` | `page.once("dialog", ->(dialog) { dialog.accept })` before the action |
| `find(".card").drag_to(find(".done"))` | `root.locator(".card").drag_to(root.locator(".done"))` |
| `find("input").send_keys(:enter)` | `root.locator("input").press("Enter")` |
| `page.current_window.resize_to(375, 667)` | `page.set_viewport_size(width: 375, height: 667)` |
| `expect(page).to have_text("Hello")` or `have_content` | `expect(root).to contain_text("Hello")` |
| `expect(page).to have_css(".note")` or `have_selector` | `expect(root.locator(".note")).to be_visible` |
| `expect(page).to have_button("Save")` | `expect(root.get_by_role("button", name: "Save")).to be_visible` |
| `expect(page).to have_no_css(".note")` | `expect(root.locator(".note")).to have_count(0)` |

`have_text` compares the whole text of an element, and `have_css` compares a CSS property.
The browser matches a regexp as JavaScript. Prova translates `\A`, `\z`, `\b`, `\h` and extended regexps, and raises an error for what JavaScript lacks, such as `[[:alpha:]]`.

`page.emulate_media(colorScheme: "dark")` switches to dark mode. Prova undoes this and the size of the page after the test.

For a touch screen, a language or a time zone, give a group or test [options of `new_context`](https://playwright.dev/docs/api/class-browser#browser-new-context).
They add to `config.context_options`.

```ruby
RSpec.describe MenuComponent, context_options: { hasTouch: true, isMobile: true, viewport: { width: 390, height: 844 } } do
  it "opens on a tap" do
    root = mount described_class.new
    root.get_by_role("button", name: "Menu").tap_point
    expect(root.get_by_role("navigation")).to be_visible
  end
end
```

In a Minitest class, call `context_options hasTouch: true, isMobile: true`.
Prova opens a new browser context when the options change, so keep tests with the same options together.

To check a file that the browser downloads, click in the block of `expect_download`.

```ruby
download = page.expect_download { root.get_by_role("link", name: "Export").click }
expect(File.read(download.path)).to include("Milk")
```

## Mount components and HTML

`mount` accepts ViewComponent and Phlex objects, partials, inline ERB and
trusted HTML. It replaces the contents of `#prova-root`. Scripts in the HTML
can run. Use `page` for the underlying Playwright page.

If a test calls `mount` again, timers and listeners of the first component keep
running, unless the component stops them itself.

```ruby
mount(DisclosureComponent.new(summary: "Details")) { "Body" }
mount(partial: "todos/todo", locals: { todo: todo })
mount(partial: "shared/card", locals: { title: "Tea" }) { "Body" }
mount(template: "todos/index", assigns: { todos: Todo.all }) # @todos in the view
mount(inline: "<%= render CounterComponent.new %>")
mount '<div data-controller="clock"></div>'
mount CounterComponent.new, navigate: true
render_turbo_stream '<turbo-stream action="remove" target="todo_1"></turbo-stream>'
render_turbo_stream(template: "todos/create", assigns: { todo: todo }) # create.turbo_stream.erb
```

`navigate: true` loads a full page for code that runs on initial page load.
Its layout also receives what the view passes to `content_for`, such as a title.
The browser then drops a table row or cell outside of a table, so mount those without it.
For a layout written in Phlex, set `config.layout = -> { AppLayout }`.
Prova serves the harness at `/__prova__/harness` only in the Rails test
environment. Rendering uses a test request whose host is Prova's server, so links and
frames built with `_url` helpers load in the browser. Use a system test for sign-in
forms or navigation across pages.

A page refresh, such as one from `broadcasts_refreshes`, brings back what `mount` rendered. Open a page of the app to test it,
and wait for its subscription.

```ruby
page.goto("/posts/#{post.id}")
expect(page.locator("turbo-cable-stream-source[connected]")).to be_attached
perform_enqueued_jobs do
  post.update!(title: "New")
  expect(page.get_by_text("New")).to be_visible
end
```

Prova works with ViewComponent 3.27 and 4.
Use `with_request_url`, `with_controller_class` or `with_variant` around a mount,
for example if the component calls `url_for` or `current_page?`. Prova keeps ViewComponent's test helpers on a
separate object so their `page` method cannot replace Playwright's.

```ruby
with_request_url("/todos?x=1") { mount CounterComponent.new }
mount_preview(:with_start, from: CounterComponentPreview, params: { start: 7 })
```

`mount_preview` leaves out the layout of the preview, because the page already has
one. It also takes `navigate: true` and `layout`. A preview can inherit from `Lookbook::Preview`, for example to
show a Phlex component, but `ViewComponent::Preview.all` does not include it.

This file checks every preview for render errors, JavaScript errors and accessibility violations.
The accessibility check needs axe-core. ViewComponent only finds previews in `test/components/previews`
by itself. If yours are in `spec`, add the directory, or the file has no examples and passes:

```ruby
# config/application.rb
config.view_component.previews.paths << Rails.root.join("spec/components/previews").to_s
```

```ruby
# spec/browser/previews_spec.rb
require "rails_helper"

RSpec.describe "Component previews" do
  ViewComponent::Preview.all.each do |preview|
    preview.examples.each do |name|
      it "#{preview.preview_name} #{name}" do
        expect(mount_preview(name, from: preview)).to be_accessible
      end
    end
  end
end
```

## Sign in

`cookies` works as in a Rails integration test. It sets cookies in the browser
and in the request that renders the component. Turbo Frames and Action Cable
connections receive them too. Action Cable keeps the user of an open connection,
so sign in before mounting a component with a subscription. The `sign_in_as` helper from
`bin/rails generate authentication` works without changes.

```ruby
class AccountMenuTest < Prova::TestCase
  include SessionTestHelper

  test "shows the signed-in user" do
    sign_in_as users(:one)
    root = mount AccountMenuComponent.new
    expect_element(root).to_contain_text("one@example.com")
  end
end
```

Rails does not generate this helper for RSpec. Add it to `spec/rails_helper.rb`.

```ruby
module SignInHelper
  def sign_in_as(user)
    Current.session = user.sessions.create!
    jar = ActionDispatch::TestRequest.create.cookie_jar
    jar.signed[:session_id] = Current.session.id
    cookies[:session_id] = jar[:session_id]
  end
end

RSpec.configure do |config|
  config.include SignInHelper, type: :browser
end
```

With Devise, include its integration helpers and call `sign_in user` before
`mount`. Components can call `current_user` and `user_signed_in?`, also for
guests. In Minitest, include the module in the test class.

```ruby
RSpec.configure do |config|
  config.include Devise::Test::IntegrationHelpers, type: :browser
end
```

Other Warden apps can use `login_as` from `Warden::Test::Helpers`.
Prova clears cookies after each test.

`mount` does not render the layout again. If the test checks the user in the layout,
use `mount component, navigate: true` after signing in.

## Fake requests and time

Call `page.route` before `mount` to answer a request of the browser, and `page.clock` to control its time.
The handler of a route takes two arguments. Use `route.abort` to fail the request.

```ruby
page.route("https://api.example.com/rates", ->(route, _request) { route.fulfill(json: { usd: 150 }) })
page.clock.install(time: Time.utc(2030, 1, 1))
root = mount RatesComponent.new
expect(root).to contain_text("150")
page.clock.fast_forward("05:00") # Skips five minutes and fires the timers that are due
```

The app runs in the test process. WebMock and `travel_to` work there for requests
that Ruby sends and times that it renders, but do not change the browser.
Call `page.clock.set_fixed_time(Time.current)` after `travel_to` to give the browser the same time.
Prova removes routes and restores the clock of the browser after each test, unless the isolation is `none`.

Headless Chromium does not let a page copy to the clipboard without a permission. Firefox and WebKit do not need it, and do not know its name.

```ruby
page.context.grant_permissions(["clipboard-read", "clipboard-write"])
root.get_by_role("button", name: "Copy").click
expect(root).to contain_text("Copied")
expect(page.evaluate("navigator.clipboard.readText()")).to eq("https://example.com")
```

Rails keeps the jobs of a test, such as those of `broadcasts_to` and `broadcast_append_later_to`, until the test runs them.
Put the expectation in the block, because the request of a click can still be on its way when the click returns.

```ruby
perform_enqueued_jobs do
  root.get_by_role("button", name: "Post").click
  expect(root).to contain_text("Hello")
end
```

## Isolation and configuration

Each test process owns a browser session. Use process-based parallelism,
such as `parallelize(workers: 2)` in Minitest or the parallel_tests gem with RSpec.
Prova clears the mounted DOM, cookies and local and session storage after
each test, moves the mouse out of the page, and removes `page.on` and `page.once` handlers. DOM event listeners, JavaScript state and changes to
style sheets can survive page reuse. Use `isolation: :test` for tests that leave them.
The browser does not cache what an action renders, even with `expires_in`, so that a test does not get the response of an earlier one.
Popups close after each test. If a test changes the viewport,
emulated media or the page outside `#prova-root`, also a field or the scroll position there, mounts a component with a `<script>`, or leaves a WebSocket, an `EventSource`, a timer or an animation frame, Prova loads the page again.
If a test changes routes, the clock or other page settings,
changes the viewport in Firefox, holds down a key, stores data in IndexedDB or a cache, or ends while a popup opens, the next
test starts in a new browser context. Set isolation to `none` to keep them.

| `PROVA_ISOLATION` | When the page is reset |
| --- | --- |
| `none` | Reuse the page across files |
| `file` (default) | Reload on a change of RSpec file or Minitest class |
| `test` | Reload before and after each test |
| `context` | Open a new browser context for each test, and reload after it |

Set `isolation: :test` on an RSpec group or call `isolation :test` in a
Minitest class to override the default. Configure the suite before its first
browser test. `prova watch` and `prova browser start` do not read `spec/rails_helper.rb`, so set `browser` and
`launch_args` in `config/initializers/prova.rb`, inside `if Rails.env.test?`.

```ruby
Prova.configure do |config|
  config.browser = :chromium
  config.viewport = { width: 1280, height: 720 }
  config.context_options = { locale: "ja-JP", colorScheme: "dark" }
  config.layout = "application"
  config.parent_controller = "ActionController::Base"
  config.render_controller = "ApplicationController"
  config.action_timeout = 5_000
  config.expect_timeout = 5_000
  config.settle_timeout = 2_000
  config.fail_on_js_errors = true
  config.ignore_js_errors = [] # Such as ["https://tags.example.com/", /\AKnown problem/]
  config.trace = :off
  config.artifacts_dir = "tmp/prova"
end
```

`context_options` takes any other option of Playwright's `new_context` method
and is empty by default. Timeouts are in milliseconds. Here and in expectations, a duration such as `5.seconds` also works. In Playwright, a timeout of 0 has no limit, so do not set `expect_timeout` or `action_timeout` to 0 to skip the wait. After mounting, Prova waits for the style sheets and scripts of the component, fetch, XHR,
Turbo, Turbo Stream subscriptions and Stimulus connections. In Firefox, it does not wait for the imports of a
`<script type="module">` without `src`. A broadcast sent
right after `mount` reaches the component. Expose the Stimulus application as
`window.Stimulus` to enable the connection check. If the wait times out,
Prova warns and returns the locator. It also warns if a Turbo Frame, style sheet or script does not load, or a file that a module imports, or an image of the app in an `<img>`. Playwright assertions retry separately.

## Debug failures

Uncaught JavaScript errors fail the test, and so do errors in Stimulus controllers and Turbo Streams. With a source map, they name the source file instead of the bundle.
To skip the errors of a script that you cannot change, add a part of the text that the failure shows, such as the URL of the script, to `config.ignore_js_errors`. Server exceptions propagate with
their Ruby backtraces, also from Action Cable. Errors in a `stream_from` block only reach the Rails log. An exception that Rails turns into a 4xx response, such as `ActiveRecord::RecordNotFound`, does not fail the test. A failed test also names such exceptions and the jobs that did not run, says if Action Cable refused the connection or a subscription, if a Turbo Stream found no element to change or if Stimulus did not connect a controller, and shows the first errors in the browser console.
A failed expectation in a `page.route`, `page.on` or `page.expose_function` handler fails the test. Prova waits up to `settle_timeout` for handlers that are still running when the test ends. Look in `tmp/prova` for `failure.png`, `dom.html` and
`console.log`, which names the file behind each line.
Set `PROVA_TRACE=retain_on_failure` to keep Playwright traces for failures or
`PROVA_TRACE=on` for every test. Traces and screenshots may contain test data.

```sh
PROVA_TRACE=retain_on_failure bundle exec rspec spec/browser
npx playwright show-trace tmp/prova/TEST_DIRECTORY/trace.zip
```

Use `HEADED=1` and call `pause` in a test to open the Playwright inspector.
Use `PROVA_STATS=1` to print timings at shutdown. Set `PROVA_CHANNEL=chrome`
or `PROVA_EXECUTABLE_PATH` to use an installed browser. Set `PLAYWRIGHT_CLI`
to override the default driver at `./node_modules/.bin/playwright`.

`page.evaluate` has no time limit, so a script that never finishes blocks the whole run. Limit each test on CI, where no debugger waits for you. The test then fails, and the next one runs:

```ruby
# RSpec, in spec/rails_helper.rb after require "prova/rspec"
RSpec.configure do |config|
  config.around(:each, type: :browser) do |example|
    Timeout.timeout(60, Prova::Error, "The test took more than 60 seconds") { example.run }
  end
end if ENV["CI"]

# Minitest, in test/test_helper.rb after require "prova/minitest"
class Prova::TestCase
  def run = Timeout.timeout(60, Prova::Error, "The test took more than 60 seconds") { super }
end if ENV["CI"]
```

## Check accessibility

Install [axe-core](https://github.com/dequelabs/axe-core) with
`npm install --save-dev axe-core`, then check an element and its descendants. Pass `page`
to check the whole page. The check does not look inside iframes.

```ruby
expect(root).to be_accessible                            # RSpec
expect_element(root).to_be_accessible                    # Minitest
expect(root).to be_accessible(except: ["color-contrast"], tags: ["wcag2a", "wcag2aa"])
```

A failure lists each rule with its impact and the matching elements. Use
`except` to skip rules and `tags` to select rule sets. Automated rules find
only some problems. The check raises an error for a hidden element, so open a dialog or menu first.
Set `config.axe_path` if axe-core is not in `node_modules`.

## Check the structure of a component

Compare the roles, names and texts of the elements, as a screen reader gets them. Unlike a screenshot,
the snapshot does not depend on the browser, the OS or the fonts.

```ruby
expect(root).to match_aria_snapshot(<<~YAML)                   # RSpec
  - heading "Todos" [level=2]
  - list:
    - listitem: Milk
    - listitem: /\\d+ eggs/
YAML
expect_element(root).to_match_aria_snapshot('- button "Save"') # Minitest
```

`puts root.aria_snapshot` prints the current structure to start from. The elements must be in this order, but the
component can have others too. See [the syntax](https://playwright.dev/docs/aria-snapshots) for more.

## Compare screenshots

```ruby
expect(button).to match_screenshot("save")            # RSpec
expect_element(button).to_match_screenshot("save")   # Minitest
```

Use a unique name per test file. Prova waits until a capture
equals the baseline or the previous capture. If the element keeps changing, the failure shows where.
A capture waits for `<img>` elements to load and for a chart on a canvas to stop moving, but not for images in CSS.
The first run writes a PNG under `__screenshots__` beside the test and fails
so you can review the baseline. The filename includes the browser and OS.
Commit the reviewed PNG. Set `PROVA_UPDATE_SCREENSHOTS=1` for a targeted
run to replace it. A mismatch saves the actual image and a `-diff.png` with
the changed pixels in red under `tmp/prova`, in the same directories as the baseline.
A new baseline has a copy there too. To get the baselines of another OS, let CI upload `tmp/prova`, and commit the images from it.

Allow small rendering differences with `max_diff_pixels`. Other options, such
as `mask` and `style`, go to Playwright's screenshot method.

```ruby
expect(button).to match_screenshot("save", max_diff_pixels: 20)
expect(card).to match_screenshot("card", mask: [card.locator("time")])
```

A mask covers the box of the element, and the width of that box follows its
text. If the text changes, give the element a fixed width.

## Run on CI

`bin/rails test` and `bundle exec rspec` also run the browser tests, so CI needs
Node.js and a browser. Commit `package.json` and `package-lock.json`. On GitHub
Actions, add these steps before the tests in `.github/workflows/ci.yml`.

```yaml
- uses: actions/setup-node@v6
  with:
    node-version: 22
    cache: npm
- run: npm ci
- run: npx playwright install --with-deps --only-shell chromium
```

`--only-shell` skips the larger Chromium that `headless = false` opens. Add this
step after the tests to keep the screenshots of failed tests.

```yaml
- uses: actions/upload-artifact@v4
  if: failure()
  with:
    name: prova
    path: tmp/prova/
    if-no-files-found: ignore
```

## Rerun tests on save

Run `bin/prova watch` in your application directory on a system with
`fork`. It preloads Rails in the test environment and runs each suite in a
child process. Press Enter to run everything, `f` to retry failures from the
last run, or `q` to quit.

Pass files or directories to run only the tests in them, such as `bin/prova watch spec/browser/todos`.

Editing a browser test runs that file. Component templates, Ruby classes and
Stimulus controllers select tests by filename, such as `counter_component_spec.rb` and `counter_spec.rb` for `counter_component.rb`. Unmatched changes, also to
helpers, factories and fixtures, run both browser suites. Changes to `config/`, `lib/`, `Gemfile.lock` or code that the app loads at boot, and a new Ruby file in `app/`, restart the
watcher.

To reuse a local browser across ordinary test commands, run
`bin/prova browser start` and later `bin/prova browser stop`. The watcher
reuses a running browser and stops only the one it started. Set
`PROVA_WS_ENDPOINT` to use a Playwright browser server you manage.

Prova can use a browser in another container. Run `playwright run-server` there, with the version
of Playwright that Prova uses, and set both addresses where the tests run:

```sh
PROVA_WS_ENDPOINT=ws://browser:3000/ PROVA_SERVER_HOST=$(hostname -i) bundle exec rspec spec/browser
```

Prova then serves the app at that address instead of `127.0.0.1`, so other machines in the network can reach it.
Do not publish the port of the browser server, because it has no password. Browsers treat the address as insecure,
so APIs such as the clipboard are missing. `launch_args` and `HEADED` do not apply to that browser.

## Develop Prova

```sh
bundle install
npm ci
npx playwright install chromium firefox webkit
bundle exec rake
PROVA_BROWSER=firefox bundle exec rake
PROVA_BROWSER=webkit bundle exec rake
```

The test suite boots a Rails app in `spec/dummy` with in-memory SQLite.
It also runs seven deliberately failing examples in a subprocess to check
the messages and artifacts. Prova calls the Ruby client's internal
`_assertions` API. Check both assertion adapters when upgrading Playwright.

## License

[MIT](LICENSE.txt)
