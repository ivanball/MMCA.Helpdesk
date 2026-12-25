using System.Buffers.Text;
using System.Collections.Concurrent;
using System.Net;
using System.Security.Claims;
using System.Text;
using System.Text.Json;
using AwesomeAssertions;
using Bunit;
using Bunit.TestDoubles;
using Microsoft.AspNetCore.Components;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.AspNetCore.TestHost;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging;
using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Options;
using MMCA.Common.Shared.Abstractions;
using MMCA.Common.Shared.Auth.Requests;
using MMCA.Common.Shared.Auth.Responses;
using MMCA.Common.Testing.UI;
using MMCA.Common.UI.Common.Settings;
// template:begin notifications
using MMCA.Common.UI.Components.Notifications;
// template:end notifications
using MMCA.Common.UI.Services.Auth;
using MMCA.Common.UI.Services.Auth.Tokens;
using MMCA.Helpdesk.UI.Web.Components.Layout;
using MMCA.Helpdesk.UI.Web.Components.Pages.SignIn;
using MMCA.Helpdesk.UI.Web.Tests.Hosting;
using Moq;
using Xunit;

namespace MMCA.Helpdesk.UI.Web.Tests.SignIn;

/// <summary>
/// A signed-in person's theme and language live in their browser only. This app's API has no endpoint
/// that stores them, so opening a page, changing either one and signing in send it nothing and log
/// nothing, and both choices are still there after a reload.
/// </summary>
/// <remarks>
/// The pages render with bUnit over the shared UI services the REAL host registered, so what the host
/// wires is what runs. The API is a recorder behind the host's own <c>APIClient</c> that answers 404,
/// as the API does for an address it does not have. One <see cref="Page"/> is one page load; the
/// <see cref="Browser"/> outlives it and keeps what a browser keeps.
/// </remarks>
public sealed class DevicePreferencesTests(HelpdeskUiHostApplicationFactory factory)
    : IClassFixture<HelpdeskUiHostApplicationFactory>
{
    private const string ToDark = "Switch to dark mode";
    private const string ToLight = "Switch to light mode";

    private static CancellationToken Cancel => Xunit.TestContext.Current.CancellationToken;

    [Fact]
    public async Task OpeningAPage_SendsTheApiNoPreferenceCall()
    {
        await using var browser = new Browser(factory);
        await using var page = browser.OpenPage();

        page.RenderLayout();

        browser.Problems.Should().BeEmpty();
        browser.PreferenceCalls.Should().BeEmpty("the API stores no preferences to read");
    }

    [Fact]
    public async Task ChangingTheTheme_SendsTheApiNoPreferenceCall()
    {
        await using var browser = new Browser(factory);
        await using var page = browser.OpenPage();
        var layout = page.RenderLayout();

        await ThemeButton(layout, ToDark).ClickAsync();

        browser.StoredTheme.Should().Be("dark", "the choice must have been made for its calls to mean anything");
        browser.PreferenceCalls.Should().BeEmpty("the API has no endpoint that stores a theme");
        browser.Problems.Should().BeEmpty("a theme change that worked is not a problem to report");
    }

    // template:begin spanish
    [Fact]
    public async Task ChangingTheLanguage_SendsTheApiNoPreferenceCall()
    {
        await using var browser = new Browser(factory);
        await using var page = browser.OpenPage();
        var layout = page.RenderLayout();

        await ChooseSpanishAsync(layout);

        page.LeftFor.Should().StartWith("/culture/set?culture=es", "the choice must have been made for its calls to mean anything");
        browser.PreferenceCalls.Should().BeEmpty("the API has no endpoint that stores a language");
        browser.Problems.Should().BeEmpty("a language change that worked is not a problem to report");
    }

    // template:end spanish
    [Fact]
    public async Task SigningIn_SendsTheApiNoPreferenceCall()
    {
        await using var browser = new Browser(factory);
        await using var page = browser.OpenPage();

        await page.SignInAsync();

        page.LeftFor.Should().Be("/", "the sign-in must have completed for its calls to mean anything");
        browser.PreferenceCalls.Should().BeEmpty("the API has no endpoint that returns a theme or a language");
        browser.Problems.Should().BeEmpty("a sign-in that worked is not a problem to report");
    }

    [Fact]
    public async Task TheTheme_SurvivesAReloadAndASignIn()
    {
        await using var browser = new Browser(factory);
        await using (var page = browser.OpenPage())
        {
            await ThemeButton(page.RenderLayout(), ToDark).ClickAsync();
        }

        await using (var signIn = browser.OpenPage())
        {
            await signIn.SignInAsync();
        }

        await using var reloaded = browser.OpenPage();
        var layout = reloaded.RenderLayout();

        await layout.WaitForAssertionAsync(() => ThemeButton(layout, ToLight).Should().NotBeNull());
        browser.StoredTheme.Should().Be("dark");
    }

    // template:begin spanish
    [Fact]
    public async Task TheLanguage_SurvivesAReloadAndASignIn()
    {
        await using var browser = new Browser(factory);
        (await browser.LanguageOfAsync("/login")).Should().Be("en", "a new browser starts in English");
        await using (var page = browser.OpenPage())
        {
            await ChooseSpanishAsync(page.RenderLayout());
            await browser.FollowAsync(page.LeftFor!);
        }

        await using (var signIn = browser.OpenPage())
        {
            await signIn.SignInAsync();
            await browser.FollowAsync(signIn.LeftFor!);
        }

        (await browser.LanguageOfAsync("/login")).Should().Be("es", "the language cookie outlives the page and the sign-in");
    }

    private static async Task ChooseSpanishAsync(IRenderedComponent<MainLayout> layout)
    {
        await layout.Find(".culture-switcher").ClickAsync();
        var languages = await layout.WaitForElementsAsync("div.mud-menu-item");
        await languages.Single(item => item.TextContent.Contains("Espa\u00f1ol", StringComparison.Ordinal)).ClickAsync();
    }

    // template:end spanish
    private static AngleSharp.Dom.IElement ThemeButton(IRenderedComponent<MainLayout> layout, string label) =>
        layout.Find($"button[aria-label='{label}']");

    /// <summary>One person's browser: its stored theme, its cookies, and the host it talks to.</summary>
    private sealed class Browser : IAsyncDisposable
    {
        private readonly ConcurrentQueue<string> _apiCalls = new();
        private readonly ProblemLog _problems = new();
        private readonly Mock<ITokenStorageService> _tokens = new();
        private readonly WebApplicationFactory<Program> _host;
        private readonly HttpClient _http;
        private ServiceDescriptor[] _sharedUi = [];

        public Browser(HelpdeskUiHostApplicationFactory factory)
        {
            _tokens.Setup(tokens => tokens.GetAccessTokenAsync()).ReturnsAsync(FreshAccessToken());
            _host = factory.WithWebHostBuilder(builder => builder.ConfigureTestServices(services =>
            {
                // What the host itself registered for the shared UI, before the doubles below.
                _sharedUi = [.. services.Where(descriptor => descriptor.ServiceType.Assembly.Equals(typeof(ApiSettings).Assembly))];

                services.AddScoped(_ => _tokens.Object);
                services.AddHttpClient("APIClient").ConfigurePrimaryHttpMessageHandler(() => new ApiWithoutPreferences(_apiCalls));
                services.AddSingleton<ILoggerProvider>(_problems);
            }));
            _http = _host.CreateClient(new WebApplicationFactoryClientOptions { BaseAddress = new Uri("https://localhost") });

            // Start-up has its own warnings (an unencrypted key ring in a test); only the page's count.
            _problems.Entries.Clear();
        }

        public string? StoredTheme { get; private set; }

        public IEnumerable<string> PreferenceCalls =>
            _apiCalls.Where(call => call.Contains("preferences", StringComparison.OrdinalIgnoreCase));

        public IEnumerable<string> Problems => _problems.Entries;

        /// <summary>What the browser does when the page's script stores a theme.</summary>
        public bool StoreTheme(string? theme)
        {
            StoredTheme = theme;
            return true;
        }

        public Page OpenPage() => new(this, _sharedUi, _host.Services, _tokens.Object, _problems);

        /// <summary>Loads an address the page left for, redirects included.</summary>
        public async Task FollowAsync(string address)
        {
            using var response = await _http.GetAsync(new Uri(address, UriKind.Relative), Cancel);
            response.StatusCode.Should().Be(HttpStatusCode.OK);
        }

        /// <summary>The language the host renders a page in for this browser.</summary>
        public async Task<string> LanguageOfAsync(string address)
        {
            var html = await _http.GetStringAsync(new Uri(address, UriKind.Relative), Cancel);
            return html.Split("<html lang=\"", 2)[1].Split('"', 2)[0];
        }

        public async ValueTask DisposeAsync()
        {
            _http.Dispose();
            await _host.DisposeAsync();
            _problems.Dispose();
        }

        /// <summary>An unsigned token that has not run out: the browser side reads its expiry only.</summary>
        private static string FreshAccessToken()
        {
            var payload = JsonSerializer.SerializeToUtf8Bytes(new { sub = "77", exp = DateTimeOffset.UtcNow.AddHours(1).ToUnixTimeSeconds() });
            return $"{Base64Url.EncodeToString(Encoding.UTF8.GetBytes("{\"alg\":\"none\"}"))}.{Base64Url.EncodeToString(payload)}.unsigned";
        }
    }

    /// <summary>One page load: a new circuit's services over the browser that opened it.</summary>
    private sealed class Page : BunitComponentTestBase
    {
        public Page(
            Browser browser,
            IEnumerable<ServiceDescriptor> sharedUi,
            IServiceProvider host,
            ITokenStorageService tokens,
            ILoggerProvider problems)
        {
            foreach (var descriptor in sharedUi)
            {
                Services.Add(descriptor);
            }

            Services.AddSingleton(host.GetRequiredService<IHttpClientFactory>());
            Services.AddSingleton(host.GetRequiredService<IOptions<ApiSettings>>());
            Services.AddSingleton(tokens);
            Services.AddSingleton(problems);

            var auth = new Mock<IAuthUIService>();
            auth.Setup(a => a.LoginAsync(It.IsAny<LoginRequest>(), It.IsAny<CancellationToken>()))
                .ReturnsAsync(Result.Success(new AuthenticationResponse("access", "refresh", DateTime.UtcNow.AddMinutes(15))));
            Services.AddSingleton(auth.Object);

            // template:begin notifications
            // The listener would open a hub connection; NotificationListenerLayoutTests covers it.
            ComponentFactories.AddStub<NotificationListener>();

            // template:end notifications
            var theme = JSInterop.SetupModule("./_content/MMCA.Common.UI/theme.js");
            theme.Mode = JSRuntimeMode.Loose;
            theme.Setup<string?>("get").SetResult(browser.StoredTheme);
            theme.SetupVoid("set", call => browser.StoreTheme((string?)call.Arguments[0])).SetVoidResult();

            // After every Services.Add call: SetRendererInfo freezes the service provider.
            SetRendererInfo(new RendererInfo("Server", isInteractive: true));
        }

        /// <summary>The address the page left for with a full page load, when it did.</summary>
        public string? LeftFor =>
            Navigation.History.Where(entry => entry.Options.ForceLoad)
                .Select(entry => Navigation.ToAbsoluteUri(entry.Uri).PathAndQuery)
                .LastOrDefault();

        private BunitNavigationManager Navigation => Services.GetRequiredService<BunitNavigationManager>();

        public IRenderedComponent<MainLayout> RenderLayout() =>
            RenderAs<MainLayout>(SignedIn(), parameters => parameters.Add(layout => layout.Body, _ => { }));

        public async Task SignInAsync()
        {
            Navigation.NavigateTo("/login");
            var cut = RenderUnderTest<SignInRoute>(_ => { });
            await cut.Find("input[autocomplete^='email']").InputAsync(new ChangeEventArgs { Value = "ada@example.com" });
            await cut.Find("input[autocomplete='current-password']").InputAsync(new ChangeEventArgs { Value = "Str0ng!Passw0rd" });
            await cut.Find("form").SubmitAsync();
            await cut.WaitForAssertionAsync(() => LeftFor.Should().NotBeNull("a completed sign-in leaves the page"));
        }

        private static ClaimsPrincipal SignedIn() =>
            new(new ClaimsIdentity([new Claim("sub", "77"), new Claim(ClaimTypes.Name, "Signed In Person")], authenticationType: "Test"));
    }

    /// <summary>Records each call and answers as the API does for an address it does not have.</summary>
    private sealed class ApiWithoutPreferences(ConcurrentQueue<string> calls) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            calls.Enqueue($"{request.Method} {request.RequestUri!.AbsolutePath}");
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.NotFound) { RequestMessage = request });
        }
    }

    /// <summary>
    /// Keeps every warning and error logged, by the page and by the host's API client alike. MudBlazor's own
    /// categories are left out: it reports its script as missing, because bUnit runs no script.
    /// </summary>
    private sealed class ProblemLog : ILoggerProvider, ILogger
    {
        public ConcurrentQueue<string> Entries { get; } = new();

        public ILogger CreateLogger(string categoryName) =>
            categoryName.StartsWith("MudBlazor", StringComparison.Ordinal) ? NullLogger.Instance : this;

        public IDisposable? BeginScope<TState>(TState state)
            where TState : notnull => null;

        public bool IsEnabled(LogLevel logLevel) => logLevel >= LogLevel.Warning;

        public void Log<TState>(LogLevel logLevel, EventId eventId, TState state, Exception? exception, Func<TState, Exception?, string> formatter)
        {
            if (IsEnabled(logLevel))
            {
                Entries.Enqueue($"{logLevel}: {formatter(state, exception)}");
            }
        }

        public void Dispose()
        {
        }
    }
}
