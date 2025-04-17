

# Supported Operators
 
| Category     | Operators                                     |
|--------------|-----------------------------------------------|
| Comparison   | `$eq`, `$ne`, `$gt`, `$gte`, `$lt`, `$lte`   |
| Set          | `$in`, `$nin`                                 |
| Boolean      | `$and`, `$or`, `$not`                         |
| Pattern      | `$regex`                                      |
| Presence     | `$exists`, `$present`                         |
| Nested Match | `$elemMatch`, `$every`                        |
 
Mongory extension:
- `$present` - checks if the record is not empty or false, nil
- `$every` – checks that all elements in an array match the condition
 
Operators can be chained from symbols:
 
```ruby
{ :age.gte => 18, :status.in => %w[active archived] }
```
 
> Note: Symbol operator snippets (like `:age.gt`) are opt-in and enabled via:
>
> ```ruby
> Mongory.enable_symbol_snippets!
> ```