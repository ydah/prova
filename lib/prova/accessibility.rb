# frozen_string_literal: true

module Prova
  # Runs axe-core on an element and its descendants.
  class Accessibility
    LOADED = "() => Boolean(window.axe)"
    LOAD = "(_element, source) => { (0, eval)(source) }"
    # Returns a string if axe-core would find no violations only because it checks nothing.
    RUN = <<~JS
      (element, options) => {
        const shown = element.checkVisibility({ visibilityProperty: true }) || getComputedStyle(element).display === "contents";
        if (!shown) return "The element is hidden, so axe-core cannot check it";
        const known = new Set(window.axe.getRules().flatMap(({ ruleId, tags }) => [ruleId, ...tags]));
        // Some levels of WCAG have no rule.
        const unknown = [options.runOnly ?? []].flat().filter(tag => typeof tag === "string" && !known.has(tag) && !/^wcag2[0-9]?a{1,3}$/.test(tag));
        if (unknown.length) return `axe-core does not know the tags ${unknown.join(", ")}`;
        return window.__prova__.realTime(() => window.axe.run(element, options)).then(({ violations, passes, incomplete, inapplicable }) => {
          if (![violations, passes, incomplete, inapplicable].some(rules => rules.length)) return `No axe-core rule ran with ${JSON.stringify(options)}`;
          return violations.map(({ id, impact, help, helpUrl, nodes }) => ({ id, impact, help, helpUrl, html: nodes.map(node => node.html) }));
        });
      }
    JS

    attr_reader :failure_message

    def initialize(except: [], tags: nil)
      @options = { rules: Array(except).to_h { |rule| [rule, { enabled: false }] } }
      @options[:runOnly] = tags if tags
    end

    def matches?(target)
      locator = target.is_a?(Playwright::Page) ? target.locator(":root") : target
      locator.evaluate(LOAD, arg: source) unless locator.evaluate(LOADED)
      violations = locator.evaluate(RUN, arg: @options)
      raise Error, violations if violations.is_a?(String)

      @failure_message = "Expected no accessibility violations, found #{violations.length}:\n#{violations.map { |v| describe(v) }.join("\n")}"
      violations.empty?
    end

    def description = "be accessible"
    def failure_message_when_negated = "Expected accessibility violations, found none"

    private

    def source
      File.read(Prova.config.axe_path)
    rescue Errno::ENOENT
      raise Error, "Cannot find #{Prova.config.axe_path}. Run npm install --save-dev axe-core"
    end

    def describe(violation)
      id, impact, help, url, html = violation.values_at("id", "impact", "help", "helpUrl", "html")
      ["  #{id} (#{impact}): #{help}", *html.map { |element| "    #{element}" }, "    #{url}"].join("\n")
    end
  end
end
