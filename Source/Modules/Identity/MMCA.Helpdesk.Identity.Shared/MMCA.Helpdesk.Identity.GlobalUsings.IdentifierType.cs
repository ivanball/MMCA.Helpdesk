// Identity module entity identifier type aliases.
// The account uses a database-generated integer ID (the [IdValueGenerated] attribute on the domain
// entity). This file is linked into every project solution-wide via Directory.Build.props, so an
// alias here may only name a type every project can see: a primitive. Always use the alias instead
// of the raw primitive.
global using UserIdentifierType = int;
