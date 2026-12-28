require "rails_helper"

RSpec.describe "mount に渡せるもの" do
  context "let(:page) がページのモデルを指すとき" do
    let(:page) { Struct.new(:title).new("About") }

    it "ブラウザのページには影響しない" do
      expect(mount("<h1>#{page.title}</h1>")).to have_text("About")
    end
  end

  it "HTML の文字列を渡して、Stimulus コントローラーだけを試す" do
    root = mount <<~HTML
      <div data-controller="counter" data-counter-count-value="5">
        <output data-counter-target="output"></output>
        <button type="button" data-action="counter#increment">add</button>
      </div>
    HTML

    root.get_by_role("button", name: "add").click

    expect(root.locator("output")).to have_text("6")
  end

  it "インラインの ERB を渡す" do
    root = mount(inline: "<%= render CounterComponent.new(start: 3, label: label) %>", locals: { label: "在庫" })

    expect(root.get_by_role("status", name: "在庫")).to have_text("3")
  end

  it "マッチャーを and でつなげる" do
    root = mount CounterComponent.new(start: 1)

    expect(root.get_by_role("status")).to have_text("1").and be_visible
    expect { expect(root.get_by_role("status")).to have_text("1").and be_empty(timeout: 300) }
      .to raise_error(RSpec::Expectations::ExpectationNotMetError, /empty/)
  end

  it "and でつなげたマッチャーは、失敗を評価し直さない" do
    root = mount "<p>early</p><script>{ const p = document.querySelector('p'); setTimeout(() => { p.textContent = 'late' }, 400) }</script>"
    allow(Prova.config).to receive(:expect_timeout).and_return(300)

    expect { expect(root).to have_text("late").and be_visible }
      .to raise_error(RSpec::Expectations::ExpectationNotMetError, /late/)
  end

  it "checks another element with a matcher that failed before, and describes a matcher" do
    root = mount "<p>one</p><b>two</b>"
    matcher = have_text("two", timeout: 100)
    expect(root.locator("p")).not_to have_text("two")
    expect([root.locator("p"), root.locator("b")].map { |element| matcher.matches?(element) }).to eq([false, true])
    expect([matcher, be_accessible].map(&:description)).to eq(['have text "two"', "be accessible"])
  end

  it "raises the error of Playwright for expect_element outside of Minitest" do
    stub_const("Minitest::Assertion", Class.new(StandardError))
    element = expect_element(mount("<p>one</p>"), timeout: 100)
    expect { element.to_have_text("two") }.to raise_error(Playwright::AssertionError, /two/)
    expect([:to_have_text, :have_text].map { |name| element.respond_to?(name) }).to eq([true, false])
  end

  it "answers only the paths that Prova uses" do
    root = mount "<p>one</p>"
    statuses = %w[harness mounts/abc session other].map { |path| page.evaluate("(path) => fetch(path).then(response => response.status)", arg: "/__prova__/#{path}") }
    expect(statuses).to eq([200, 404, 204, 404])
    expect(root).to have_text("one")
  end

  it "_url ヘルパーが、テスト用サーバーを指す" do
    Todo.create!(title: "絶対 URL の行")

    root = mount(inline: '<turbo-frame id="todos" src="<%= todos_url %>"></turbo-frame>')

    expect(root.get_by_role("listitem")).to have_text("絶対 URL の行")
  end

  it "パーシャルを渡す" do
    todo = Todo.create!(title: "パーシャルの行")

    root = mount(partial: "todos/todo", locals: { todo: todo })

    expect(root.get_by_role("listitem")).to have_text("パーシャルの行")
    expect(root.get_by_role("listitem")).to have_id("todo_#{todo.id}")
  end

  [false, true].each do |navigate|
    it "attaches declarative shadow roots, given navigate: #{navigate}" do
      root = mount(<<~HTML, navigate: navigate)
        <x-card><template shadowrootmode="open"><style>b { color: rgb(1, 2, 3) }</style><b><slot></slot></b>
          <x-icon><template shadowrootmode="open"><i>nested</i><script>window.shadowRan = true</script></template></x-icon>
        </template>title</x-card>
        <template id="plain"><p>kept</p></template>
      HTML
      expect(root.locator("b")).to have_css("color", "rgb(1, 2, 3)")
      expect(root.locator("i")).to have_text("nested")
      expect(page.evaluate("[window.shadowRan, document.querySelectorAll('template').length]")).to eq([true, 1])
    end
  end

  context "when the last test left the mouse on a button", order: :defined do
    let(:button) { mount('<style>button:hover { color: rgb(255, 0, 0) }</style><button>save</button>').get_by_role("button") }

    [false, true].each do |reload|
      it("clicks it, given a harness that changes: #{reload}") do
        button.click
        page.evaluate("document.body.dataset.changed = 1") if reload
      end

      it("starts without :hover, given a harness that changed: #{reload}") do
        button
        sleep 0.1
        expect(page.evaluate("document.querySelector('button').matches(':hover')")).to be(false)
      end
    end
  end

  context "when a component changes the element it mounts in", order: :defined do
    let(:button) { mount("<button>open</button>").get_by_role("button") }

    it("makes its parent inert") { button.evaluate("(button) => { button.parentElement.inert = true }") }
    it("leaves the next component usable") { button.click(timeout: 1_000) }
  end

  it "focuses the autofocus field on every mount, after its listeners are ready" do
    form = <<~HTML
      <input hidden autofocus><input id="name" autofocus>
      <script>
        focused = 0;
        setTimeout(() => document.getElementById("name").addEventListener("focus", () => focused++));
      </script>
    HTML
    mount("<input autofocus>")
    # The browser focuses a field by itself once for each page, in a later frame.
    page.evaluate("() => new Promise((resolve) => requestAnimationFrame(() => requestAnimationFrame(() => resolve(null))))")
    2.times do
      expect(mount(form).locator("#name")).to be_focused
      expect(page.evaluate("focused")).to eq(1)
    end
    own = mount('<input autofocus><button>own</button><script>document.querySelector("button").focus()</script>')
    expect(own.get_by_role("button")).to be_focused
  end

  it "gives a view its instance variables for one mount" do
    source = "<p><%= @title.inspect %> <%= size.inspect %></p>"
    expect(mount(inline: source, assigns: { title: "Hello" }, locals: { size: 1 })).to have_text('"Hello" 1')
    expect(mount(inline: source, locals: { size: 2 })).to have_text("nil 2")
  end

  it "rejects an option that has no effect" do
    expect { mount("<p>text</p>") { |root| expect(root).to have_text("other") } }.to raise_error(ArgumentError, /block/)
    expect { mount("<p>text</p>", navigat: true) }.to raise_error(ArgumentError, /navigat/)
    expect { mount(CounterComponent.new, locals: { start: 1 }) }.to raise_error(ArgumentError, /locals/)
  end

  it "keeps the component when a link, a form or a reload visits the page again" do
    root = mount('<a href="#more">More</a><form><button>Search</button></form><p>kept</p>')
    [-> { root.get_by_role("link").click }, -> { root.get_by_role("button").click }].each do |visit|
      page.evaluate("() => { window.visited = false; addEventListener('turbo:load', () => { window.visited = true }, { once: true }) }")
      visit.call
      page.wait_for_function("() => window.visited")
      expect(root).to contain_text("kept")
    end
    page.reload
    expect(root).to contain_text("kept")
    expect(mount("<p>next</p>")).to have_text("next")
  end

  it "keeps the component when the back button loads the page again" do
    root = mount("<p>kept</p>")
    page.goto("/up")
    page.go_back
    expect(root).to have_text("kept")
  end

  it "keeps table rows and cells, and runs their scripts" do
    root = mount(<<~HTML)
      <!-- row -->
      <tr><td>name</td><td><button onclick="this.textContent = 'saved'">save</button></td></tr>
      <tr><td><script>document.currentScript.parentElement.append("ran")</script></td></tr>
    HTML
    root.get_by_role("button").click
    expect(root.locator("tr:has(td) > td")).to have_text(["name", "saved", /ran/])
    Todo.create!(title: "framed")
    expect(mount(inline: '<td><turbo-frame id="todos" src="<%= todos_url %>"></turbo-frame></td>').locator("td li")).to have_text("framed")
    expect(mount("<tbody><tr><th>head</th></tr></tbody>").locator("tbody > tr > th")).to have_text("head")
  end

  it "gives content_for to the layout of a full page, for one mount" do
    head = "document.querySelector('head meta[name=note]')?.content ?? null"
    mount(inline: '<% content_for(:head) { tag.meta(name: "note", content: "a&b") } %><p>page</p>', navigate: true, layout: "application")
    expect(page.evaluate(head)).to eq("a&b")
    mount("<p>next</p>", navigate: true)
    expect(page.evaluate(head)).to be_nil
  end

  it "navigate: true では、ページを読み込み直して表示する" do
    root = mount CounterComponent.new(start: 7), navigate: true

    root.get_by_role("button", name: "+1").click

    expect(root.get_by_role("status")).to have_text("8")
    expect(page.url).to include("/__prova__/mounts/")
  end

  it "部品の構造を match_aria_snapshot で確かめる" do
    root = mount("<h2>Todos</h2><ul><li>Milk</li><li>Tea</li><li>12 eggs</li></ul><button>Save</button>")

    expect(root).to match_aria_snapshot(<<~YAML)
      - heading "Todos" [level=2]
      - list:
        - listitem: Milk
        - listitem: /\\d+ eggs/
    YAML
    expect(root).not_to match_aria_snapshot("- list:\n  - listitem: 12 eggs\n  - listitem: Milk")
    expect(root.aria_snapshot).to include('- button "Save"')
    expect_element(root).to_match_aria_snapshot('- button "Save"')
  end

  it "ページを移動したあとのテストでも、ハーネスページに戻って動く" do
    page.goto("/up")

    root = mount CounterComponent.new(start: 1)

    expect(root.get_by_role("status")).to have_text("1")
    expect(page.url).to end_with("/__prova__/harness")
  end
end
