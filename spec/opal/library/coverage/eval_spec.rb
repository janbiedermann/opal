# backtick_javascript: true
require 'spec_helper'
require 'coverage'

# The eval: mode's registry semantics, below the instrumented compile that
# only the dedicated COVERAGE=true job builds (so the ruby/spec
# library/coverage suite exercises those): the keyword start form's result
# shape, the folding of an eval's file argument onto the key the file
# registered under, the within-session merge, and the "(eval at ...)"
# shape entry for a file-less eval. The counters here come straight from
# Opal.coverage_register, the seam instrumented files call.
describe 'Coverage eval mode' do
  it 'answers the keyword start form as {lines: ...} hashes' do
    Coverage.start(lines: true, eval: true)
    `Opal.coverage_register('/cov_eval_spec/a.rb', 3, [1, 3])`
    result = Coverage.result
    result['/cov_eval_spec/a.rb'].should == { lines: [0, nil, 0] }
  end

  it 'folds the file argument onto the registered path' do
    Coverage.start(lines: true, eval: true)
    `Opal.coverage_register('/cov_eval_spec/b.rb', 3, [1])`
    opts = {}
    Coverage.eval_coverage("2\n3\n", '/cov_eval_spec/b', 2, opts)
    opts[:coverage].should == true
    opts[:coverage_path].should == '/cov_eval_spec/b.rb'
    Coverage.result
  end

  it 'merges a re-registered path within the session' do
    Coverage.start(lines: true, eval: true)
    `Opal.coverage_register('/cov_eval_spec/c.rb', 5, [1, 5])`
    `Opal.coverage_register('/cov_eval_spec/c.rb', 7, [6, 7])`
    result = Coverage.result
    result['/cov_eval_spec/c.rb'].should == { lines: [0, nil, nil, nil, 0, 0, 0] }
  end

  it 'pads the source to the line argument' do
    Coverage.start(lines: true, eval: true)
    opts = {}
    source = Coverage.eval_coverage("x\n", '/cov_eval_spec/d.rb', 4, opts)
    source.lines.size.should == 4
    source.should == "\n\n\nx\n"
    Coverage.result
  end

  it 'registers a file-less eval as an uncounted (eval at ...) entry' do
    Coverage.start(lines: true, eval: true)
    opts = {}
    Coverage.eval_coverage("1\n2\n", nil, nil, opts, 1)
    opts.key?(:coverage).should == false
    result = Coverage.result
    key = result.keys.find { |k| k.start_with?('(eval at ') }
    key.should be_kind_of String
    key.to_s.should include 'coverage/eval_spec.rb:'
    result[key].should == { lines: [nil, nil] }
  end

  it 'answers plain arrays in the bare start form' do
    Coverage.start
    `Opal.coverage_register('/cov_eval_spec/e.rb', 2, [1, 2])`
    result = Coverage.result
    result['/cov_eval_spec/e.rb'].should == [0, 0]
  end

  it 'supports the eval mode' do
    Coverage.supported?(:eval).should == true
  end
end
