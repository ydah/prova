# Changelog

## Unreleased

- Save the browser console as `console.log` when a test fails
- Include stack traces in JavaScript errors and report errors from popups
- Report `ScriptError` exceptions such as `NotImplementedError` from the server
- Stop viewport, route, clock, media and other page settings from reaching the next test
- Close popups after each test
- Stop a navigation started at the end of a test from failing it or the next one
- Print all messages in English

## v0.1.0 - 2026-12-19

- Initial release