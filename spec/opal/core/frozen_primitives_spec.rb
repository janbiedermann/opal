describe 'Frozen primitives' do
  it 'answers FrozenError with the CRuby message on an instance variable write' do
    -> { nil.instance_variable_set(:@x, 1) }.should raise_error(FrozenError, "can't modify frozen NilClass: nil")
    -> { true.instance_variable_set(:@x, 1) }.should raise_error(FrozenError, "can't modify frozen TrueClass: true")
    -> { false.instance_variable_set(:@x, 1) }.should raise_error(FrozenError, "can't modify frozen FalseClass: false")
    -> { 0.instance_variable_set(:@x, 1) }.should raise_error(FrozenError, "can't modify frozen Integer: 0")
    -> { 1.5.instance_variable_set(:@x, 1) }.should raise_error(FrozenError, "can't modify frozen Float: 1.5")
  end

  it 'answers it from an attr writer defined on an immediate class' do
    class TrueClass
      attr_writer :opal_frozen_primitives_attr
    end

    -> { true.opal_frozen_primitives_attr = 1 }
      .should raise_error(FrozenError, "can't modify frozen TrueClass: true")
  end
end
