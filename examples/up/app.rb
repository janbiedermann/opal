# The browser side of this example: `use Opal::Assets` in config.ru
# compiles this entry (and its require graph) on request, so the index
# page's <script src="/app.js"> runs the two files below as one bundle.
# Open the page and check the browser console.
require_relative "greeter"

Greeter.new.greet
