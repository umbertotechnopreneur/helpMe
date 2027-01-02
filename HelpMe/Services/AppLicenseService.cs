// SPDX-License-Identifier: MIT
using Microsoft.Extensions.Logging;
using HelpMe.Models;
#if WINDOWS
using System.Runtime.InteropServices;
using VibeWare.Licensing;
using Windows.ApplicationModel;
using Windows.Services.Store;
#endif

namespace HelpMe.Services;

/// <summary>Reads the application license state used by commercial feature guards.</summary>
public interface IAppLicenseService
{
    #region Properties

    AppLicense Current { get; }

    #endregion

    #region Methods

    /// <summary>Refreshes the current application license state.</summary>
    Task RefreshAsync(CancellationToken cancellationToken);

    #endregion
}

/// <summary>Uses Store licensing for Store packages and the local counter for direct Windows releases.</summary>
public sealed class AppLicenseService(ILogger<AppLicenseService> logger, TimeProvider clock) : IAppLicenseService
{
    #region Fields

    private AppLicense _license = new(AppLicenseState.Unavailable);
#if WINDOWS
    private LocalTrial? _localTrial;
#endif

    #endregion

    #region Properties

    public AppLicense Current
    {
        get
        {
#if WINDOWS
            if (_localTrial is { } local)
            {
                var status = local.Status;
                var state = status.StateInvalid ? AppLicenseState.LocalTrialUnverifiable
                    : status.IsExpired ? AppLicenseState.LocalTrialEnded : AppLicenseState.LocalTrial;
                return new(state,
                    status.ExpiresAt);
            }
#endif
            return _license.At(clock.GetUtcNow());
        }
    }

    #endregion

    #region Methods

    /// <summary>Loads the direct trial or refreshes the Store entitlement for the current distribution.</summary>
    public async Task RefreshAsync(CancellationToken cancellationToken)
    {
        cancellationToken.ThrowIfCancellationRequested();
        if (IsDevelopmentBuild)
        {
            _license = new(AppLicenseState.Development);
            logger.LogDebug("Commercial licensing is disabled in Debug builds.");
            return;
        }
#if WINDOWS
        uint length = 0;
        var identityResult = GetCurrentPackageFullName(ref length, IntPtr.Zero);
        if (identityResult == 15700) // APPMODEL_ERROR_NO_PACKAGE
        {
            RefreshLocalTrial();
            return;
        }
        _license = new(AppLicenseState.Unavailable);
        try
        {
            if (identityResult != 122)
            {
                throw new InvalidOperationException("Unable to resolve the Windows package identity.");
            }
            if (UsesLocalTrial(Package.Current.Id.Name))
            {
                RefreshLocalTrial();
                return;
            }
            var window = GetConsoleWindow();
            if (window == IntPtr.Zero)
            {
                throw new InvalidOperationException("A console window is required to initialize Store licensing.");
            }
            var context = StoreContext.GetDefault();
            WinRT.Interop.InitializeWithWindow.Initialize(context, window);
            var license = await context.GetAppLicenseAsync().AsTask(cancellationToken).ConfigureAwait(false);
            _license = new(license.IsTrial
                ? license.IsActive ? AppLicenseState.Trial : AppLicenseState.Expired
                : license.IsActive ? AppLicenseState.Full : AppLicenseState.Unlicensed,
                license.IsTrial ? license.ExpirationDate : null);
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception exception)
        {
            logger.LogWarning("Store license could not be read. ErrorType={ErrorType}, HResult={HResult}",
                exception.GetType().Name, exception.HResult);
        }
#else
        _license = new(AppLicenseState.Source);
        logger.LogDebug("Commercial licensing is not used by this source build.");
        await Task.CompletedTask;
#endif
    }

    #endregion

    #region Properties

    private static bool IsDevelopmentBuild
    {
        get
        {
#if DEBUG
            return true;
#else
            return false;
#endif
        }
    }

    #endregion

    /// <summary>Identifies the separately signed direct-distribution package.</summary>
    internal static bool UsesLocalTrial(string packageName) =>
        string.Equals(packageName, "VibeWare.HelpMe", StringComparison.OrdinalIgnoreCase);

#if WINDOWS
    #region Implementation

    /// <summary>Opens or refreshes the shared direct-distribution trial.</summary>
    private void RefreshLocalTrial()
    {
        if (_localTrial is null) _localTrial = LocalTrial.Open("helpme", clock);
        else _localTrial.Refresh();
    }

    /// <summary>Checks package identity without reading a manifest or using executable location as entitlement.</summary>
    [DllImport("kernel32.dll", ExactSpelling = true)]
    private static extern int GetCurrentPackageFullName(ref uint packageFullNameLength, IntPtr packageFullName);

    /// <summary>Obtains this process's console owner for the desktop Store API.</summary>
    [DllImport("kernel32.dll", ExactSpelling = true)]
    private static extern IntPtr GetConsoleWindow();

    #endregion
#endif
}
