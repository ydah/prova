require "rails_helper"

RSpec.describe TodoFrameComponent do
  it "Turbo Frame が実ルートから、未コミットのレコードを読み込む" do
    Todo.create!(title: "牛乳を買う")

    frame = mount described_class.new

    expect(frame.get_by_role("listitem")).to have_text("牛乳を買う")
  end

  it "前のテストのレコードは残っていない（トランザクションで巻き戻る）" do
    frame = mount described_class.new

    expect(frame.locator("turbo-frame#todos ul")).to be_attached
    expect(frame.get_by_role("listitem")).to have_count(0)
  end

  it "マウントした直後のブロードキャストを受け取れる" do
    root = mount(inline: '<%= turbo_stream_from "todos" %><ul id="list"></ul>')

    Turbo::StreamsChannel.broadcast_append_to("todos", target: "list", html: "<li>届いた行</li>")
    Turbo::StreamsChannel.broadcast_append_later_to("todos", target: "list", html: "<li>ジョブの行</li>")
    perform_enqueued_jobs

    expect(root.get_by_text("届いた行")).to be_visible
    expect(root.get_by_text("ジョブの行")).to be_visible
  end

  it "Turbo Stream を適用できる" do
    frame = mount described_class.new

    render_turbo_stream <<~HTML
      <turbo-stream action="append" target="todos"><template><p>追加された行</p></template></turbo-stream>
    HTML

    expect(frame.get_by_text("追加された行")).to be_visible
  end

  it "applies the Turbo Stream view of a controller" do
    frame = mount described_class.new
    todo = Todo.create!(title: "Milk")
    render_turbo_stream(template: "todos/create", assigns: { todo: todo })
    expect(frame.locator("#todo_#{todo.id}")).to have_text("Milk")
    render_turbo_stream(inline: "<%= turbo_stream.remove todo %>", locals: { todo: todo })
    expect(frame.locator("#todo_#{todo.id}")).to have_count(0)
  end

  it "does not accept a stream without an action" do
    expect { render_turbo_stream(partial: "todos/todo", locals: { todo: Todo.create!(title: "Milk") }) }
      .to raise_error(ArgumentError, /found no <turbo-stream> in "<li/)
    expect { render_turbo_stream("") }.not_to raise_error
  end
end
