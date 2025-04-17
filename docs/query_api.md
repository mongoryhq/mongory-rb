

# Query API Reference
 
### Registering Models
 
To allow calling `.mongory` on collections, use `register`:
 
```ruby
Mongory.register(Array)
Mongory.register(ActiveRecord::Relation)
User.where(status: 'active').mongory.where(:age.gte => 18, :name.regex => "^S.+")
```

If you prefer not to register the type globally, you can also use `Mongory.build_query` to create a query instance manually:

```ruby
Mongory.build_query(User.where(status: 'active')).where(:age.gte => 18, :name.regex => "^S.+")
```
 
This injects a `.mongory` method via an internal extension module.
 
- `.where(cond)` → adds `$and` condition
- `.or(*conds)` → adds `$or` conditions
- `.not(cond)` → wraps condition in `$not`
- `.limit(n)` → restricts result size
- `.pluck(:field1, :field2)` → extract fields from each record
 
Internally, the query is compiled into a matcher tree using the `QueryMatcher` and `ConditionConverter`.