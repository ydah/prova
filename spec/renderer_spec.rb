# frozen_string_literal: true

require "rails_helper"

# Prova uses this renderer in an app without ViewComponent.
RSpec.describe Prova::Renderer do
  subject(:renderer) { described_class.new(ApplicationController, host: "127.0.0.1:1234") }

  def render(source) = renderer.render(inline: source)

  before { Rails.application.reload_routes_unless_loaded }

  it "explains what mount cannot render" do
    expect { renderer.render(nil) }.to raise_error(ArgumentError, /needs a component, HTML or an option/)
    expect { renderer.render(CounterComponent) }.to raise_error(ArgumentError, /such as CounterComponent\.new/)
    expect { renderer.render("todos/index") }.to output(%r{use template: "todos/index"}).to_stderr
    expect { renderer.render("todos/todo") }.to output(%r{use partial: "todos/todo"}).to_stderr
    expect { renderer.render("and/or") }.not_to output.to_stderr
  end

  it "gives a block to a partial, as <%= render 'card', title: 'x' do %> does" do
    card = { partial: "todos/card", locals: { title: "x" } }
    expect(renderer.render(**card) { |number| "<#{number}>" }).to eq("<h2>x</h2>&lt;1&gt;\n")
    expect(renderer.render(**card) { "<b>y</b>".html_safe }).to eq("<h2>x</h2><b>y</b>\n")
    expect { renderer.render(inline: "x") { "y" } }.to raise_error(ArgumentError, /block only with a component or partial/)
  end

  it "names the setting to change for a controller of an API-only app" do
    renderer.with_controller_class(stub_const("ApiController", Class.new(ActionController::API))) do
      expect(renderer.render("<p>Hello</p>")).to eq("<p>Hello</p>")
      expect { render("Hello") }.to raise_error(Prova::Error, /ApiController cannot render views\. Set config\.render_controller/)
    end
  end

  it "renders with the URL of a request" do
    source = "<%= request.fullpath %> <%= params[:x] %> <%= url_for(x: 2) %> <%= todos_url %>"
    renderer.with_request_url("/todos?x=1") do
      expect(render(source)).to eq("/todos?x=1 1 /todos?x=2 http://127.0.0.1:1234/todos")
      renderer.with_request_url("/todos") { expect(render("<%= request.fullpath %>")).to eq("/todos") }
      expect(render("<%= current_page?('/todos') %>")).to eq("true")
    end
    renderer.with_request_url("/todos?x=why?") { expect(render("<%= params[:x] %>")).to eq("why?") }
    expect(render("<%= request.fullpath %>[<%= params[:x] %>]")).to eq("/[]")
  end

  it "gives a component a session and a response" do
    expect(render("<% session[:x] = 1 %><%= session[:x] %> <%= response.status %>")).to eq("1 200")
  end

  it "renders with a controller class and a variant" do
    source = "<%= controller.class %> <%= request.path %> <%= lookup_context.variants.inspect %>"
    expect(render(source)).to eq("ApplicationController / []")
    renderer.with_request_url("/todos") do
      renderer.with_controller_class(TodosController) do
        renderer.with_variant(:phone) { expect(render(source)).to eq("TodosController /todos [:phone]") }
      end
      expect(render(source)).to eq("ApplicationController /todos []")
    end
    renderer.with_controller_class(TodosController) { expect(render(source)).to eq("TodosController / []") }
    renderer.with_variant(:phone) do
      expect(render(source)).to eq("ApplicationController / [:phone]")
      renderer.with_request_url("/todos") { expect(render(source)).to eq("ApplicationController /todos [:phone]") }
    end
    expect(render(source)).to eq("ApplicationController / []")
  end
end
