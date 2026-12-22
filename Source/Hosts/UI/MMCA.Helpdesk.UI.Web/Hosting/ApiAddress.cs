namespace MMCA.Helpdesk.UI.Web.Hosting;

/// <summary>
/// The API address this host uses everywhere: the typed API client, <c>Api:ApiEndpoint</c> and the
/// sign-in registrations. Under the local stack this host is configured with the service-discovery
/// name <c>https+http://web</c>, which only an <c>IHttpClientFactory</c> client resolves (through the
/// discovery handler <c>AddServiceDefaults</c> adds). The framework's live-message hub client opens
/// its own WebSocket on <c>Api:ApiEndpoint</c>, and a WebSocket client refuses that scheme, so no
/// live message would ever arrive. The orchestrator also injects the concrete endpoint of every
/// resource this host references into configuration (<c>services:web:https:0</c>,
/// <c>services:web:http:0</c>), so the name is replaced by that endpoint here, before anything reads
/// the address.
/// </summary>
/// <remarks>
/// Configuration only: no discovery type and no network call. The schemes are tried in the order the
/// name lists them, and the first endpoint found that is an absolute http(s) address wins. An address
/// that is not a discovery name (an absolute http(s) address, as a deployment sets) and a name with no
/// injected endpoint (a host started without the orchestrator) are returned unchanged, so the
/// discovery handler still resolves the latter for the typed client.
/// </remarks>
internal static class ApiAddress
{
    /// <summary>Returns the concrete endpoint for a discovery name the orchestrator injected one for.</summary>
    /// <param name="configuration">The host's configuration.</param>
    /// <param name="address">The configured address (<c>Api:BaseAddress</c>).</param>
    /// <returns>The injected endpoint, or <paramref name="address"/> unchanged.</returns>
    internal static string Resolve(IConfiguration configuration, string address)
    {
        ArgumentNullException.ThrowIfNull(configuration);

        if (!Uri.TryCreate(address, UriKind.Absolute, out var name) || !name.Scheme.Contains('+', StringComparison.Ordinal))
        {
            return address;
        }

        foreach (var scheme in name.Scheme.Split('+', StringSplitOptions.RemoveEmptyEntries))
        {
            var endpoint = configuration[$"services:{name.Host}:{scheme}:0"];
            if (Uri.TryCreate(endpoint, UriKind.Absolute, out var resolved)
                && (resolved.Scheme == Uri.UriSchemeHttps || resolved.Scheme == Uri.UriSchemeHttp))
            {
                return endpoint;
            }
        }

        return address;
    }
}
