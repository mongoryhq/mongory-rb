

# Architecture Overview

Mongory-rb is built from modular components:

- **QueryBuilder**: chainable query API
- **ConditionConverter**: transforms flat conditions into matcher trees
- **Converters**: normalize keys and values
- **Matchers**: perform evaluation per operator
- **Debugger**: optional trace during matching