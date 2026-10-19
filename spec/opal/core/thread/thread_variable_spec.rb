require_relative '../../../spec_helper'
require 'thread'

# The pinned spec/ruby/core/thread family never runs in the matrix (no
# Thread creation), but the thread_variable_* accessors are real; Ruby 4.1
# pins that a nil value REMOVES the key.
describe 'Thread#thread_variable_set with a nil value' do
  it 'removes the key and answers nil' do
    t = Thread.current
    t.thread_variable_set('opal_spec_lv', 52)
    t.thread_variable_set('opal_spec_lv', nil).should == nil
    t.thread_variable?('opal_spec_lv').should == false
    t.thread_variables.should_not.include?('opal_spec_lv')
  end
end
