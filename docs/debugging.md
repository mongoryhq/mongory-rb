

# Debugging

Enable match trace to inspect evaluation flow:

```ruby
Mongory.debugger.enable

records.mongory
  .where(:age => 18)
  .to_a

Mongory.debugger.disable
```

Matcher output will be indented with visual feedback.

You can also render the matcher tree structure:

```ruby
query = records.mongory.where(:age => 18)
query.explain
```