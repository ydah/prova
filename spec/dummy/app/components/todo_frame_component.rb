class TodoFrameComponent < ViewComponent::Base
  erb_template <<~ERB
    <section aria-label="やること">
      <turbo-frame id="todos" src="<%= helpers.todos_path %>">読み込み中…</turbo-frame>
    </section>
  ERB
end
