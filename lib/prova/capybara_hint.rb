# frozen_string_literal: true

module Prova
  # Names the replacement for a method of Capybara, ViewComponent's test helpers or RSpec in the error of a test.
  module CapybaraHint
    button = 'root.get_by_role("button", name: "Save")'
    note = 'root.locator(".note")'
    field = 'root.get_by_label("Name")'
    dialog = 'page.once("dialog", ->(dialog) { dialog.%s }) before the action'
    REPLACEMENTS = {
      "click_on" => "#{button}.click", "click_button" => "#{button}.click",
      "click_link" => 'root.get_by_role("link", name: "Edit").click',
      "fill_in" => "#{field}.fill(\"Alice\")", "set" => "#{field}.fill(\"Alice\")", "value" => "#{field}.input_value",
      "fill_in_rich_textarea" => 'root.locator("trix-editor").fill("Hello")', "send_keys" => "#{field}.press(\"Enter\")",
      "select" => 'root.get_by_label("Size").select_option(label: "M")',
      "attach_file" => 'root.get_by_label("Image").set_input_files("a.png")',
      "check" => 'root.get_by_label("Agree").check', "uncheck" => 'root.get_by_label("Agree").uncheck',
      "choose" => 'root.get_by_label("Small").check',
      "accept_confirm" => format(dialog, "accept"), "accept_alert" => format(dialog, "accept"), "dismiss_confirm" => format(dialog, "dismiss"),
      "find" => note, "first" => "#{note}.first", "all" => "#{note}.all", "find_button" => button, "find_field" => field,
      "within" => 'root.locator(".card").get_by_text("Hello")',
      "text" => "root.inner_text", "visit" => 'page.goto("/todos")', "refresh" => "page.reload", "current_path" => "page.url",
      "html" => "page.content", "execute_script" => 'page.evaluate("document.title")', "evaluate_script" => 'page.evaluate("document.title")',
      "take_screenshot" => 'page.screenshot(path: "tmp/page.png")', "render_inline" => "mount CounterComponent.new",
      "has_content?" => 'expect(root).to contain_text("Hello")',
      "has_selector?" => "expect(#{note}).to be_visible", "has_button?" => "expect(#{button}).to be_visible",
      "has_link?" => 'expect(root.get_by_role("link", name: "Edit")).to be_visible',
      "has_field?" => "expect(#{field}).to be_visible", "has_checked_field?" => 'expect(root.get_by_label("Agree")).to be_checked',
      "has_current_path?" => 'expect(page).to have_url(/todos/)',
      "has_no_content?" => 'expect(root).not_to contain_text("Hello")', "has_no_text?" => 'expect(root).not_to contain_text("Hello")',
      "has_no_css?" => "expect(#{note}).to have_count(0)", "has_no_selector?" => "expect(#{note}).to have_count(0)",
      "expect" => 'expect_element(root).to_have_text("Hello")',
      "assert_text" => 'expect_element(root).to_contain_text("Hello")',
      "assert_selector" => "expect_element(#{note}).to_be_visible",
      "assert_no_text" => 'expect_element(root).not_to_contain_text("Hello")',
      "assert_no_selector" => "expect_element(#{note}).to_have_count(0)"
    }.freeze

    def self.for(error)
      if error.is_a?(NoMethodError) && receiver?(error, ElementExpectation)
        return "expect_element has no #{method_name(error)}. Its methods start with to_ or not_to_, for example expect_element(root).to_have_text(\"Hello\")"
      end

      name = case error
             when NameError then missing_method(error)
             # Ruby has a select too, which waits for files.
             when TypeError then error.backtrace&.first.to_s[/\b(select)'\z/, 1]
             else error&.message.to_s[/#<Playwright::.* to respond to `(has_\w+\?)`/, 1]
             end
      "Prova does not have #{name.sub(/\Ahas_(.+)\?/, 'have_\1')}. Use for example #{REPLACEMENTS[name]}" if REPLACEMENTS.key?(name)
    end

    # RSpec calls the method of the module that the configuration includes last.
    def self.conflict(test)
      return unless %i[page have_text].any? { |name| test.method(name).owner.name.to_s.start_with?("Capybara::") }

      'Capybara replaces methods of Prova. Move require "prova/rspec" after the lines that include Capybara::DSL or Capybara::RSpecMatchers'
    end

    def self.missing_method(error)
      method_name(error) if receiver?(error, DSL, Playwright::Locator, Playwright::Page)
    end

    # Minitest copies an error whose arguments it cannot dump, such as a locator. The copy only has the message.
    def self.method_name(error) = (error.name || error.message[/\Aundefined method [`'](\w+)'/, 1]).to_s

    def self.receiver?(error, *types)
      types.any? { |type| type === error.receiver }
    rescue ArgumentError
      copied = error.message[/ for an instance of (\S+)/, 1]&.safe_constantize
      copied.is_a?(Class) && types.any? { |type| copied <= type }
    end
    private_class_method :missing_method, :method_name, :receiver?
  end
end
