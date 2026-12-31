require "rails_helper"

RSpec.describe "Browser runtime", isolation: :context do
  it "says what a matcher checks if it gets something else" do
    root = mount("<p>text</p>")
    expect { expect(page).to have_text("text") }.to raise_error(Prova::Error, /have_text checks an element.*mount/)
    expect { expect_element(page).not_to_be_visible }.to raise_error(Prova::Error, /be_visible checks an element/)
    expect { expect(root).to have_title("x") }.to raise_error(Prova::Error, /have_title checks the page/)
    expect { expect(root.inner_text).to have_text("text") }.to raise_error(Prova::Error, /have_text checks an element.*String/)
  end

  it "names a file that a module imports and that did not load" do
    page.route("**/outer.js", ->(route, _) { route.fulfill(contentType: "text/javascript", body: 'import "./typo.js"') })
    expect { until_warning { mount '<script type="module">import "/outer.js"</script>' } }
      .to output(%r{\A\[prova\] The page did not load http://\S+/typo\.js\n\z}).to_stderr
  end

  it "names a missing file that keeps a Stimulus controller from connecting" do
    page.route("**/late_controller.js", ->(route, _) { route.fulfill(contentType: "text/javascript", body: 'import "./typo.js"') })
    mount '<script type="module">import("/late_controller.js").catch(() => { window.tried = true })</script>'
    page.wait_for_function("window.tried")
    allow(Prova.config).to receive(:settle_timeout).and_return(100)
    expect { mount '<p data-controller="late"></p>' }
      .to output(%r{waiting for stimulus:late\. The page did not load http://\S+/typo\.js$}).to_stderr
  end

  it "names the style sheets and scripts of a component that did not load, once" do
    { "missing.css" => '<link rel="stylesheet" href="/missing.css">', "missing.js" => '<script src="/missing.js"></script>' }.each do |file, html|
      expect { until_warning { mount html } }.to output(%r{\A\[prova\] The page did not load http://\S+/#{file}\n\z}).to_stderr
      expect { until_warning { mount html } }.not_to output.to_stderr
    end
  end

  it "runs the scripts of a component in the order of a page" do
    page.route("**/*.js", lambda do |route, request|
      sleep 0.05 if request.url.end_with?("/slow.js")
      route.fulfill(contentType: "text/javascript", body: "(window.order ??= []).push('#{request.url[%r{[^/]+(?=\.js)}]}')")
    end)
    mount <<~HTML
      <script type="module">order.push("module")</script>
      <script>window.order = ["first"]</script>
      <script src="/slow.js"></script>
      <script>order.push("inline")</script>
      <script src="/deferred.js" defer></script>
      <script src="/missing/file.css" type="text/css"></script>
      <script src="/quick.js"></script>
      <script>order.push("last")</script>
    HTML
    page.wait_for_function("order.length === 7")
    expect(page.evaluate("order")).to eq(%w[first slow inline quick last module deferred])
  end

  it "runs the other scripts of a component if one does not load" do
    html = '<p>old</p><script src="/no_library.js"></script><script>document.querySelector("p").textContent = "new"</script>'
    expect { until_warning { expect(mount(html)).to have_text("new") } }.to output(/did not load/).to_stderr
  end

  it "names a script file that other scripts of the component wait for" do
    page.route("**/library.js", ->(route, _) {})
    allow(Prova.config).to receive(:settle_timeout).and_return(100)
    expect { mount '<script src="/library.js"></script><script>library()</script>' }.to output(%r{Timed out after 100ms waiting for http://\S+/library\.js$}).to_stderr
  end

  describe "with files that load slowly" do
    before do
      page.route("**/late.*", lambda do |route, request|
        sleep 0.1
        type, body = request.url.end_with?("css") ? ["text/css", "p { color: rgb(1, 2, 3) }"] : ["text/javascript", "document.querySelector('p').textContent = 'new'"]
        route.fulfill(contentType: type, body: body)
      end)
    end

    { "a style sheet" => '<link rel="stylesheet" href="/late.css">', "an imported style sheet" => '<style>@import "/late.css";</style>' }.each do |name, html|
      it "shows a component with #{name}, also to its script" do
        mount %(#{html}<p>text</p><script>window.color = getComputedStyle(document.querySelector("p")).color</script>)
        expect(page.evaluate("[color, getComputedStyle(document.querySelector('p')).color]")).to eq(["rgb(1, 2, 3)"] * 2)
      end
    end

    { "a module" => '<script type="module" src="/late.js"></script>', "a deferred script" => '<script src="/late.js" defer></script>',
      "an async script" => '<script src="/late.js" async></script>', "an import of an inline module" => '<script type="module">import "/late.js"</script>' }.each do |name, html|
      it "waits for #{name} of a component" do
        skip "Firefox does not run inline modules in order" if name.end_with?("inline module") && Prova.config.browser == :firefox
        mount "<p>old</p>#{html}"
        expect(page.evaluate("[document.querySelector('p').textContent, document.querySelectorAll('#prova-root script').length]")).to eq(["new", 1])
      end
    end

    it "does not wait for a style sheet that is disabled" do
      expect { mount '<link rel="stylesheet" href="/late.css" disabled><p>text</p>' }.not_to output.to_stderr
    end

    it "does not warn if a Content Security Policy refuses the module that tells the end of another" do
      policy = "script-src 'self' 'unsafe-inline' 'unsafe-eval'"
      page.evaluate("(content) => document.head.append(Object.assign(document.createElement('meta'), { httpEquiv: 'Content-Security-Policy', content }))", arg: policy)
      expect do
        expect(mount('<p>old</p><script type="module">import "/late.js"</script>')).to have_text("new")
        page.wait_for_timeout(50)
      end.not_to output.to_stderr
    end
  end

  it "does not warn about files that the page was still loading when it left" do
    page.route("**/slow.*", ->(route, _) {})
    allow(Prova.config).to receive(:settle_timeout).and_return(50)
    expect do
      mount '<script src="/slow.js" defer></script><link rel="stylesheet" href="/slow.css"><script type="module">import "/slow.mjs"</script>'
      page.goto("/up")
      page.wait_for_timeout(50)
    end.not_to output(/did not load/).to_stderr
  end

  it "names an image of the app that did not load" do
    expect do
      mount '<img src="/missing.png" alt="Milk">'
      page.wait_for_function("document.querySelector('img').complete")
      page.evaluate("new Promise((resolve) => setTimeout(resolve, 20))")
    end.to output(%r{\A\[prova\] The page did not load http://\S+/missing\.png\n\z}).to_stderr
  end

  it "does not warn about an image that the component replaces, or one from another site" do
    page.route("https://example.com/**", ->(route, _) { route.abort })
    expect do
      mount <<~HTML
        <img src="/missing.jpg" alt="Milk" onerror="this.onerror = null; this.src = 'data:image/gif;base64,R0lGODlhAQABAAAAACw='">
        <img src="https://example.com/a.png" alt="Tea">
      HTML
      page.wait_for_function("[...document.images].every((image) => image.complete) && document.images[0].src.startsWith('data:')")
      page.evaluate("new Promise((resolve) => setTimeout(resolve, 20))")
    end.not_to output.to_stderr
  end

  it "names only the first of many files that did not load" do
    fail_together = "[1, 2, 3, 4, 5].forEach(number => document.head.append(Object.assign(document.createElement('script'), { src: `blob:missing${number}` })))"
    expect { until_warning { page.evaluate(fail_together) } }.to output(/ load (\S+missing\d(, | )){3}and 2 more$/).to_stderr
  end

  def until_warning(&)
    page.expect_console_message(predicate: ->(message) { message.text.include?("did not load") }, &)
    # Prova has handled the message when the browser answers the next command.
    page.evaluate("1")
  end

  it "warns once when it cannot check Stimulus connections" do
    page.evaluate("delete window.Stimulus")
    expect { mount '<section data-controller="disclosure"></section>' }.to output(/window.Stimulus/).to_stderr
    expect { mount '<section data-controller="disclosure"></section>' }.not_to output.to_stderr
  end

  it "reports an outstanding Turbo navigation before a missing Stimulus connection" do
    page.evaluate("delete window.Stimulus")
    page.evaluate('document.documentElement.setAttribute("aria-busy", "true")')
    allow(Prova.config).to receive(:settle_timeout).and_return(0)
    expect { mount '<section data-controller="disclosure"></section>' }.to output(/waiting for turbo-drive/).to_stderr
  end

  it "warns about a Turbo Frame that does not load" do
    expect { mount '<turbo-frame id="missing" src="/nope"></turbo-frame>' }
      .to output(%r{Turbo Frame "missing" did not load http://\S+/nope\. Turbo replaced the component with the error page$}).to_stderr
    expect { mount '<turbo-frame id="todos" src="/todos"></turbo-frame>' }.not_to output.to_stderr
  end

  it "does not warn about a Turbo Frame in an error response" do
    root = nil
    expect { root = mount('<turbo-frame id="todos" src="/todos?invalid=1"></turbo-frame>') }.not_to output.to_stderr
    expect(root.inner_text).to eq("invalid")
  end

  it "does not warn about a Turbo Frame that loads after an interrupted request" do
    expect do
      mount <<~HTML
        <turbo-frame id="todos" src="/todos?slow"></turbo-frame>
        <script>{ const frame = document.querySelector("turbo-frame"); setTimeout(() => { frame.src = "/todos" }) }</script>
      HTML
      page.evaluate("document.querySelector('turbo-frame').loaded")
      render_turbo_stream("")
    end.not_to output.to_stderr
  end

  it "applies a Turbo Stream before returning" do
    root = mount('<p id="target">before</p>')
    texts = Array.new(5) do |index|
      render_turbo_stream(%(<turbo-stream action="update" target="target"><template>#{index}</template></turbo-stream>))
      root.inner_text
    end
    expect(texts).to eq(%w[0 1 2 3 4])
  end

  it "waits for fetch before returning the mounted root" do
    page.route("**/slow", ->(route, _request) { route.fulfill(body: "ready") })
    root = mount <<~HTML
      <output></output>
      <script>
        fetch("/slow").then(response => {
          document.querySelector("output").textContent = response.ok ? "ready" : "failed"
        })
      </script>
    HTML
    expect(root.locator("output").text_content).to eq("ready")
  end

  it "leaves predicate matchers to values that are not elements" do
    expect([]).to be_empty
    expect([1]).not_to be_empty
    expect { expect([1]).to be_empty }.to raise_error(RSpec::Expectations::ExpectationNotMetError, "expected `[1].empty?` to be true")
    expect(mount("<p></p>").locator("p")).to be_empty
  end

  it "waits as long as a duration says" do
    root = mount("<p>early</p>")
    page.evaluate("void setTimeout(() => document.querySelector('p').textContent = 'late', 300)")
    expect(root).to have_text("late", timeout: 5.seconds)
    expect_element(root, timeout: 1.second).to_have_text("late")
    expect { expect(root).to have_text("early", timeout: 0.1.seconds) }.to raise_error(RSpec::Expectations::ExpectationNotMetError, /timeout 100ms/)
  end
end
