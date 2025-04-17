

# Custom Matchers
 
Mongory allows you to register your own matchers using `Mongory::Matchers.register`.
 
Here's an example matcher that filters records based on their class:
 
```ruby
class ClassInMatcher < Mongory::Matchers::AbstractMatcher
  def match(subject)
    @condition.any? { |klass| subject.is_a?(klass) }
  end
 
  def check_validity!
    raise TypeError, '$classIn needs an array.' unless @condition.is_a?(Array)
    @condition.each do |klass|
      raise TypeError, '$classIn needs an array of class.' unless klass.is_a?(Class)
    end
  end
end
 
Mongory::Matchers.register(:class_in, '$classIn', ClassInMatcher)
 
[{a: 1}].mongory.where(:a.class_in => [Integer]).first
# => { a: 1 }
```
You can define any matcher behavior and attach it to a `$operator` of your choice.
Matchers can be composed, validated, and traced just like built-in ones.