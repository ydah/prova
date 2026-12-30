#!/bin/bash
# Installs the packaged gem in an app with the settings that `rails new` generates, which differ from those of spec/dummy.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

cd "$root"
gem build --strict prova.gemspec -o "$work/prova.gem"
(cd "$work" && gem unpack prova.gem && gem specification prova.gem --ruby > prova/prova.gemspec)
(cd "$work" && BUNDLE_GEMFILE="$root/Gemfile" bundle exec rails new shop --quiet --skip-bundle --skip-git --skip-docker \
  --skip-kamal --skip-solid --skip-ci --skip-rubocop --skip-brakeman --skip-bundler-audit --skip-system-test --skip-test)

cd "$work/shop"
cat >> Gemfile <<RUBY
gem "view_component"
gem "phlex-rails"
gem "lookbook"
gem "rspec-rails", group: [:development, :test]
gem "prova", path: "$work/prova", group: :test
RUBY
bundle install --quiet
bin/rails importmap:install turbo:install:importmap stimulus:install:importmap
bin/rails generate rspec:install
bin/rails generate model Product name:string stock:integer --no-test-framework
export RAILS_ENV=test
bin/rails db:prepare
bin/rails generate prova:install

cat > config/routes.rb <<'RUBY'
Rails.application.routes.draw { resources :products, only: %i[index show update] }
RUBY
cat > app/controllers/products_controller.rb <<'RUBY'
class ProductsController < ApplicationController
  def index = render(layout: false)
  def show = render(json: Product.find(params[:id]))

  def update
    product = Product.find(params[:id])
    product.update!(stock: product.stock - 1)
    render turbo_stream: turbo_stream.update("stock", product.stock.to_s)
  end
end
RUBY
mkdir -p app/views/products app/components
cat > app/views/products/index.html.erb <<'ERB'
<%= turbo_frame_tag "list" do %><% Product.all.each do |product| %><li><%= product.name %></li><% end %><% end %>
ERB
cat > app/components/product_component.rb <<'RUBY'
class ProductComponent < ViewComponent::Base
  def initialize(product:) = @product = product
end
RUBY
cat > app/components/product_component.html.erb <<'ERB'
<article data-controller="product" data-product-url-value="<%= helpers.product_path(@product) %>">
  <p role="status" id="stock"><%= @product.stock %></p>
  <button data-action="product#refresh">Refresh</button>
  <%= button_to "Buy", helpers.product_path(@product), method: :patch %>
  <%= helpers.turbo_frame_tag "list", src: helpers.products_path %>
</article>
ERB
cat > app/javascript/controllers/product_controller.js <<'JS'
import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static values = { url: String }

  async refresh() {
    const response = await fetch(this.urlValue)
    const { stock } = await response.json()
    this.element.querySelector("[role=status]").textContent = `${stock} left`
  }
}
JS
cat > spec/browser/product_spec.rb <<'RUBY'
require "rails_helper"

RSpec.describe ProductComponent do
  let(:product) { Product.create!(name: "Milk", stock: 3) }
  let(:root) { mount described_class.new(product: product) }
  let(:status) { root.get_by_role("status") }

  it "runs a Stimulus controller that reads a record of the test" do
    root.get_by_role("button", name: "Refresh").click
    expect(status).to have_text("3 left")
  end

  it "applies a Turbo Stream" do
    root.get_by_role("button", name: "Buy").click
    expect(status).to have_text("2")
  end

  it "loads a Turbo Frame" do
    expect(root.get_by_role("listitem")).to have_text(["Milk"])
  end

  it "can end right after a click" do
    root.get_by_role("button", name: "Refresh").click
  end

  it "can end on a page without storage" do
    page.goto("about:blank")
  end

  it "warns about a Turbo Frame that does not load" do
    expect { mount '<turbo-frame id="list" src="/products/0"></turbo-frame>' }.to output(/did not load/).to_stderr
  end
end
RUBY
cat > app/components/note_view.rb <<'RUBY'
class NoteView < Phlex::HTML
  def initialize(text:) = @text = text
  def view_template = p { @text }
end
RUBY
echo '<h2><%= title %></h2><%= yield %>' > app/views/products/_card.html.erb
mkdir -p test/components/previews
cat > test/components/previews/note_preview.rb <<'RUBY'
class NotePreview < Lookbook::Preview
  def phlex(text: "Hi") = render(NoteView.new(text: text))
  def partial = render("products/card", title: "Tea") { "Body" }
end
RUBY
cat > spec/browser/lookbook_spec.rb <<'RUBY'
require "rails_helper"

RSpec.describe "Lookbook" do
  it "renders its previews" do
    expect(mount_preview(:phlex, from: NotePreview)).to have_text("Hi")
    expect(mount_preview(:phlex, from: NotePreview, params: { text: "Bye" })).to have_text("Bye")
    expect(mount_preview(:partial, from: NotePreview)).to have_text("TeaBody")
  end
end
RUBY
cat > spec/browser/failing_spec.rb <<'RUBY'
require "rails_helper"

RSpec.describe "A failure" do
  it "names the exception behind a 404" do
    mount "<p>text</p>"
    expect(page.evaluate("fetch('/products/0').then((response) => response.status)")).to eq(200)
  end
end
RUBY

bundle exec rspec spec/browser/product_spec.rb spec/browser/prova_spec.rb spec/browser/lookbook_spec.rb
CI=1 bundle exec rspec spec/browser/product_spec.rb
if output=$(bundle exec rspec spec/browser/failing_spec.rb); then
  echo "The failing test passed" >&2
  exit 1
fi
grep -F "GET /products/0 answered 404: ActiveRecord::RecordNotFound" <<< "$output" || { echo "$output"; exit 1; }
