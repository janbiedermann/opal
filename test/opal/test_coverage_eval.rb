# frozen_string_literal: false
# The eval bridges (Module#module_eval, BasicObject#instance_eval,
# Kernel#eval) with the eval: coverage mode. The compiler's eval special
# forms compile plain-shape calls themselves and never reach these methods
# - send-shape calls do - and the mode's session instruments the string at
# its runtime compile, so this test measures itself even in a run whose
# program was not built with --coverage.
require "test/unit"
require "coverage"

class TestCoverageEval < Test::Unit::TestCase
  def test_eval_bridges_measure_the_string
    Coverage.start(lines: true, eval: true)
    mod = Module.new
    mod.send(:module_eval, "attr_reader :zz\n", "cov_eval_module.rb", 2)
    obj = Object.new
    obj.send(:instance_eval, "def zz; 1 + 1; end\n", "cov_eval_object.rb", 1)
    eval("1 + 1\n", binding, "cov_eval_kernel.rb", 1)
    result = Coverage.result

    # The line argument pads the snippet, and the keyword start form
    # answers {lines: ...} hashes.
    assert_equal({lines: [nil, 1]}, result["cov_eval_module.rb"])
    assert_equal({lines: [1]}, result["cov_eval_object.rb"])
    assert_equal({lines: [1]}, result["cov_eval_kernel.rb"])
    assert_equal(2, obj.zz)
  end

  def test_eval_bridges_leave_the_string_alone_without_the_mode
    Coverage.start(lines: true)
    mod = Module.new
    mod.send(:module_eval, "attr_reader :yy\n", "cov_eval_off.rb", 1)
    result = Coverage.result
    assert_nil(result["cov_eval_off.rb"])
  end
end
