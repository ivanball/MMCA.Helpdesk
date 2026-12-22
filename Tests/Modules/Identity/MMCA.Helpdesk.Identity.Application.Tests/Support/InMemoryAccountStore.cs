using System.Linq.Expressions;
using System.Reflection;
// template:begin tenancy
using MMCA.Common.Application.Interfaces;
// template:end tenancy
using MMCA.Common.Application.Interfaces.Infrastructure.Persistence;
using MMCA.Common.Domain.Entities;
using MMCA.Common.Domain.Interfaces;
using MMCA.Common.Domain.Specifications;
using MMCA.Common.Shared.Abstractions;
using MMCA.Common.Shared.DTOs;
using MMCA.Helpdesk.Identity.Domain.Users;

namespace MMCA.Helpdesk.Identity.Application.Tests.Support;

/// <summary>
/// The Identity database as the code under test sees it through <see cref="IUnitOfWork"/>, keeping
/// the three database behaviours the sign-in rules lean on:
/// <list type="bullet">
///   <item>the soft-delete filter: a removed row is invisible unless a read lifts the filters;</item>
/// template:begin tenancy
///   <item>the tenant filter: a read sees only the rows of the scope's tenant, and a scope with no
///   tenant sees none (unless it was declared all-tenants); lifting the filters lifts BOTH, as EF
///   Core's IgnoreQueryFilters does, so code that lifts them to find removed rows also crosses
///   tenants;</item>
/// template:end tenancy
/// template:begin tenancySwap
///   <item>the save: a new row is stamped with the scope's tenant (the framework's tenant save
///   interceptor), a new row in a scope with no tenant is refused, and the unique email index holds
///   per tenant over live rows.</item>
/// template:end tenancySwap
/// </list>
/// </summary>
// template:begin tenancySwap
internal sealed class InMemoryAccountStore(SwitchableTenantContext tenant) : IUnitOfWork
// template:end tenancySwap
{
    private int _nextId = 100;

    // template:begin tenancySwap
    public InMemoryUserRepository Users { get; } = new(tenant);
    // template:end tenancySwap

    /// <summary>Gets how many saves succeeded.</summary>
    public int Saves { get; private set; }

    /// template:begin tenancySwap
    /// <summary>Seeds a saved account in a tenant, with a database id.</summary>
    /// template:end tenancySwap
    /// <param name="user">The account.</param>
    /// template:begin tenancy
    /// <param name="tenantId">The tenant that owns it.</param>
    /// template:end tenancy
    /// <returns>The same account.</returns>
    // template:begin tenancySwap
    public User Seed(User user, string tenantId)
    // template:end tenancySwap
    {
        ArgumentNullException.ThrowIfNull(user);
        AssignId(user, _nextId++);
        // template:begin tenancy
        TenantStamp.Write(user, tenantId);
        // template:end tenancy
        Users.Seed(user);
        user.ClearDomainEvents();
        return user;
    }

    public IRepository<TEntity, TIdentifierType> GetRepository<TEntity, TIdentifierType>()
        where TIdentifierType : notnull
        where TEntity : AuditableAggregateRootEntity<TIdentifierType> =>
        typeof(TEntity) == typeof(User)
            ? (IRepository<TEntity, TIdentifierType>)(object)Users
            : throw NoTable(typeof(TEntity));

    public IReadRepository<TEntity, TIdentifierType> GetReadRepository<TEntity, TIdentifierType>()
        where TIdentifierType : notnull
        where TEntity : AuditableBaseEntity<TIdentifierType> =>
        typeof(TEntity) == typeof(User)
            ? (IReadRepository<TEntity, TIdentifierType>)(object)Users
            : throw NoTable(typeof(TEntity));

    public Task<int> SaveChangesAsync(CancellationToken cancellationToken = default)
    {
        var pending = Users.PendingInserts().ToList();
        // template:begin tenancy
        foreach (var user in pending)
        {
            if (string.IsNullOrEmpty(user.TenantId))
            {
                if (!tenant.IsResolved)
                {
                    Users.DiscardPendingInserts();
                    throw new InvalidOperationException(
                        "A tenant-owned row cannot be saved in a scope that resolved no tenant (the framework's tenant save interceptor refuses it).");
                }

                TenantStamp.Write(user, tenant.TenantId!);
            }
        }

        // template:end tenancy
        if (Users.AllRows.Where(user => !user.IsDeleted)
            // template:begin tenancySwap
            .GroupBy(user => (user.TenantId, Email: user.Email.Value.ToUpperInvariant()))
            // template:end tenancySwap
            .Any(group => group.Skip(1).Any()))
        {
            Users.DiscardPendingInserts();
            // template:begin tenancySwap
            throw new InvalidOperationException("Simulated unique index violation: IX_Users_TenantId_Email.");
            // template:end tenancySwap
        }

        foreach (var user in pending)
        {
            AssignId(user, _nextId++);
        }

        Users.Commit();
        Saves++;
        return Task.FromResult(pending.Count);
    }

    public void RequestExplicitKeyInsert()
    {
    }

    public Task<TResult> ExecuteInTransactionAsync<TResult>(Func<CancellationToken, Task<TResult>> operation, CancellationToken cancellationToken = default)
    {
        ArgumentNullException.ThrowIfNull(operation);
        return operation(cancellationToken);
    }

    public void Dispose()
    {
    }

    public ValueTask DisposeAsync() => ValueTask.CompletedTask;

    private static void AssignId(BaseEntity<int> entity, int id)
    {
        var property = typeof(BaseEntity<int>).GetProperty(nameof(BaseEntity<>.Id), BindingFlags.Public | BindingFlags.Instance)!;
        property.SetValue(entity, id);
    }

    private static NotSupportedException NoTable(Type entityType) =>
        new($"The Identity database holds no {entityType.Name} table.");
}
// template:begin tenancy

/// <summary>Writes the read-only tenant column the way EF Core does: through the property's private setter or its backing field.</summary>
internal static class TenantStamp
{
    public static void Write(object entity, string tenantId)
    {
        ArgumentNullException.ThrowIfNull(entity);
        for (var type = entity.GetType(); type is not null; type = type.BaseType)
        {
            var property = type.GetProperty(nameof(ITenantEntity.TenantId), BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Instance | BindingFlags.DeclaredOnly);
            var setter = property?.GetSetMethod(nonPublic: true);
            if (setter is not null)
            {
                setter.Invoke(entity, [tenantId]);
                return;
            }

            var field = type.GetFields(BindingFlags.NonPublic | BindingFlags.Instance | BindingFlags.DeclaredOnly)
                .FirstOrDefault(candidate => candidate.FieldType == typeof(string)
                    && (candidate.Name == "<TenantId>k__BackingField" || string.Equals(candidate.Name, "_tenantId", StringComparison.Ordinal)));
            if (field is not null)
            {
                field.SetValue(entity, tenantId);
                return;
            }
        }

        throw new InvalidOperationException($"{entity.GetType().Name} has no writable tenant column.");
    }
}

/// <summary>
/// The request scope's tenant, with the framework's rules (one answer per scope, an unresolved scope
/// reads nothing) and one test-only move: <see cref="StartNewScope"/>, which stands for a fresh
/// request in another tenant.
/// </summary>
internal sealed class SwitchableTenantContext : ITenantContext
{
    public string? TenantId { get; private set; }

    public bool IsResolved => TenantId is not null;

    public bool IsAllTenants { get; private set; }

    public void SetTenant(string tenantId)
    {
        ArgumentException.ThrowIfNullOrWhiteSpace(tenantId);
        if (IsAllTenants || TenantId is not null && !string.Equals(TenantId, tenantId, StringComparison.Ordinal))
        {
            throw new InvalidOperationException($"The tenant for this scope is already set and cannot change to \"{tenantId}\".");
        }

        TenantId = tenantId;
    }

    public void SetAllTenants()
    {
        if (TenantId is not null)
        {
            throw new InvalidOperationException("The tenant for this scope is already set and cannot be widened.");
        }

        IsAllTenants = true;
    }

    /// <summary>Starts a new request scope: in the given tenant, or with none resolved.</summary>
    /// <param name="tenantId">The tenant, or null for a scope that resolved none.</param>
    public void StartNewScope(string? tenantId)
    {
        TenantId = tenantId;
        IsAllTenants = false;
    }
}
// template:end tenancy

/// template:begin tenancySwap
/// <summary>A list-backed user repository with the soft-delete and tenant filters of the real one.</summary>
/// template:end tenancySwap
// template:begin tenancySwap
internal sealed class InMemoryUserRepository(SwitchableTenantContext tenant) : IRepository<User, int>
// template:end tenancySwap
{
    private readonly List<User> _rows = [];
    private readonly HashSet<User> _added = new(ReferenceEqualityComparer.Instance);

    /// template:begin tenancySwap
    /// <summary>Gets every row of every tenant, removed ones included.</summary>
    /// template:end tenancySwap
    public IReadOnlyList<User> AllRows => _rows;

    public IQueryable<User> Table => Visible(false).AsQueryable();

    public IQueryable<User> TableNoTracking => Table;

    public IQueryable<User> TableNoTrackingSingleQuery => Table;

    public IQueryable<User> TableNoTrackingSplitQuery => Table;

    public void Seed(User user) => _rows.Add(user);

    public IEnumerable<User> PendingInserts() => _added;

    public void Commit() => _added.Clear();

    public void DiscardPendingInserts()
    {
        foreach (var user in _added)
        {
            _rows.Remove(user);
        }

        _added.Clear();
    }

    public Task AddAsync(User entity, CancellationToken cancellationToken = default)
    {
        _rows.Add(entity);
        _added.Add(entity);
        return Task.CompletedTask;
    }

    public async Task AddRangeAsync(IEnumerable<User> entities, CancellationToken cancellationToken = default)
    {
        foreach (var entity in entities)
        {
            await AddAsync(entity, cancellationToken);
        }
    }

    public void SetOriginalRowVersion(User entity, byte[] rowVersion)
    {
    }

    public void SetOriginalRowVersion(IRowVersioned childEntity, byte[] rowVersion)
    {
    }

    public void TouchConcurrencyToken(User entity)
    {
    }

    public Task<int> ExecuteDeleteAsync(Expression<Func<User, bool>> where, CancellationToken cancellationToken = default) =>
        throw new NotSupportedException("Bulk deletes are not part of the sign-in rules under test.");

    public Task<int> ExecuteUpdateAsync(
        Expression<Func<User, bool>> where,
        Action<IUpdatePropertySetter<User>> setProperties,
        CancellationToken cancellationToken = default) =>
        throw new NotSupportedException("Bulk updates are not part of the sign-in rules under test.");

    public Task<User?> GetByIdAsync(int id, CancellationToken cancellationToken = default) =>
        Task.FromResult(Visible(false).FirstOrDefault(row => row.Id == id));

    public Task<User?> GetByIdAsync(int id, IEnumerable<string> includes, bool asTracking = false, CancellationToken cancellationToken = default) =>
        GetByIdAsync(id, cancellationToken);

    public Task<IReadOnlyCollection<User>> GetByIdsAsync(
        IEnumerable<int> ids,
        IEnumerable<string>? includes = null,
        bool asTracking = false,
        bool ignoreQueryFilters = false,
        CancellationToken cancellationToken = default)
    {
        var wanted = ids.ToHashSet();
        return Task.FromResult<IReadOnlyCollection<User>>([.. Visible(ignoreQueryFilters).Where(row => wanted.Contains(row.Id))]);
    }

    public Task<bool> ExistsAsync(int id, bool ignoreQueryFilters = false, CancellationToken cancellationToken = default) =>
        Task.FromResult(Visible(ignoreQueryFilters).Any(row => row.Id == id));

    public Task<bool> ExistsAsync(Expression<Func<User, bool>> where, bool ignoreQueryFilters = false, CancellationToken cancellationToken = default) =>
        Task.FromResult(Visible(ignoreQueryFilters).Any(where.Compile()));

    public Task<IReadOnlyCollection<User>> GetAllAsync(
        IEnumerable<string> includes,
        Expression<Func<User, bool>>? where = null,
        Expression<Func<User, string>>? orderBy = null,
        Expression<Func<User, User>>? select = null,
        bool asTracking = false,
        bool ignoreQueryFilters = false,
        CancellationToken cancellationToken = default) =>
        Task.FromResult<IReadOnlyCollection<User>>([.. Filter(Visible(ignoreQueryFilters), where)]);

    public Task<IReadOnlyCollection<TResult>> GetProjectedAsync<TResult>(
        Expression<Func<User, TResult>> select,
        Expression<Func<User, bool>>? where = null,
        bool asTracking = false,
        bool ignoreQueryFilters = false,
        CancellationToken cancellationToken = default) =>
        Task.FromResult<IReadOnlyCollection<TResult>>([.. Filter(Visible(ignoreQueryFilters), where).Select(select.Compile())]);

    public Task<User?> FirstOrDefaultAsync(
        Expression<Func<User, bool>> where,
        IEnumerable<string>? includes = null,
        bool asTracking = false,
        bool ignoreQueryFilters = false,
        CancellationToken cancellationToken = default) =>
        Task.FromResult(Visible(ignoreQueryFilters).FirstOrDefault(where.Compile()));

    public Task<User?> FirstOrDefaultAsync(ISpecification<User, int> specification, CancellationToken cancellationToken = default) =>
        Task.FromResult(QueryFor(specification).FirstOrDefault());

    public Task<IReadOnlyDictionary<TKey, int>> CountByAsync<TKey>(
        Expression<Func<User, TKey>> keySelector,
        Expression<Func<User, bool>>? where = null,
        CancellationToken cancellationToken = default)
        where TKey : notnull =>
        Task.FromResult<IReadOnlyDictionary<TKey, int>>(
            Filter(Visible(false), where).GroupBy(keySelector.Compile()).ToDictionary(group => group.Key, group => group.Count()));

    public Task<IReadOnlyDictionary<TKey, decimal>> SumByAsync<TKey>(
        Expression<Func<User, TKey>> keySelector,
        Expression<Func<User, decimal>> sumSelector,
        Expression<Func<User, bool>>? where = null,
        CancellationToken cancellationToken = default)
        where TKey : notnull
    {
        var sum = sumSelector.Compile();
        return Task.FromResult<IReadOnlyDictionary<TKey, decimal>>(
            Filter(Visible(false), where).GroupBy(keySelector.Compile()).ToDictionary(group => group.Key, group => group.Sum(sum)));
    }

    public Task<(IReadOnlyCollection<User> Active, IReadOnlyCollection<User> SoftDeleted)> FindIncludingDeletedAsync(
        Expression<Func<User, bool>> where,
        IEnumerable<string>? includes = null,
        bool asTracking = false,
        CancellationToken cancellationToken = default)
    {
        // template:begin tenancy
        // Lifting the soft-delete filter here lifts the tenant filter too, as in EF Core.
        // template:end tenancy
        var matching = Visible(true).Where(where.Compile()).ToList();
        IReadOnlyCollection<User> live = [.. matching.Where(row => !row.IsDeleted)];
        IReadOnlyCollection<User> removed = [.. matching.Where(row => row.IsDeleted)];
        return Task.FromResult((live, removed));
    }

    public Task<IReadOnlyCollection<BaseLookup<int>>> GetAllForLookupAsync(
        string nameProperty,
        Expression<Func<User, bool>>? where = null,
        bool asTracking = false,
        CancellationToken cancellationToken = default) =>
        throw new NotSupportedException("Lookups are not part of the sign-in rules under test.");

    public Task<int> CountAsync(CancellationToken cancellationToken = default) => Task.FromResult(Visible(false).Count());

    public Task<int> CountAsync(Expression<Func<User, bool>> where, CancellationToken cancellationToken = default) =>
        Task.FromResult(Visible(false).Count(where.Compile()));

    public Task<int> CountAsync(ISpecification<User, int> specification, CancellationToken cancellationToken = default) =>
        Task.FromResult(QueryFor(specification).Count());

    public Task<IReadOnlyCollection<User>> ListAsync(ISpecification<User, int> specification, CancellationToken cancellationToken = default) =>
        Task.FromResult<IReadOnlyCollection<User>>([.. QueryFor(specification)]);

    public Task<IReadOnlyCollection<TResult>> ListAsync<TResult>(
        ISpecification<User, int> specification,
        Expression<Func<User, TResult>> select,
        CancellationToken cancellationToken = default) =>
        Task.FromResult<IReadOnlyCollection<TResult>>([.. QueryFor(specification).Select(select)]);

    public Task<bool> AnyAsync(ISpecification<User, int> specification, CancellationToken cancellationToken = default) =>
        Task.FromResult(QueryFor(specification).Any());

    public Task<Result<KeysetCollectionResult<User>>> GetPageByCursorAsync(
        KeysetPageRequest request,
        ISpecification<User, int>? specification = null,
        CancellationToken cancellationToken = default) =>
        throw new NotSupportedException("Cursor paging is not part of the sign-in rules under test.");

    public IQueryable<User> QueryFor(ISpecification<User, int> specification)
    {
        ArgumentNullException.ThrowIfNull(specification);
        var ignoreFilters = specification is QuerySpecification<User, int> { IgnoreQueryFilters: true };
        return Visible(ignoreFilters).AsQueryable().Where(specification.Criteria);
    }

    private static IEnumerable<User> Filter(IEnumerable<User> rows, Expression<Func<User, bool>>? where) =>
        where is null ? rows : rows.Where(where.Compile());

    private IEnumerable<User> Visible(bool ignoreQueryFilters)
    {
        if (ignoreQueryFilters)
        {
            return _rows;
        }

        // template:begin tenancy
        if (tenant.IsAllTenants)
        {
            return _rows.Where(row => !row.IsDeleted);
        }

        if (!tenant.IsResolved)
        {
            return [];
        }

        // template:end tenancy
        // template:begin tenancySwap
        return _rows.Where(row => !row.IsDeleted && string.Equals(row.TenantId, tenant.TenantId, StringComparison.Ordinal));
        // template:end tenancySwap
    }
}
