// SPDX-License-Identifier: MIT
namespace HelpMe.Models;

/// <summary>Distinguishes source, development, local trial and Store entitlement states.</summary>
public enum AppLicenseState
{
    Source,
    Development,
    Full,
    Trial,
    Expired,
    Unlicensed,
    Unavailable,
    LocalTrial,
    LocalTrialEnded,
    LocalTrialUnverifiable
}

/// <summary>Describes the current Store entitlement or local trial state.</summary>
public sealed record AppLicense(AppLicenseState State, DateTimeOffset? ExpiresAt = null)
{

    #region Fields

    public const string StoreProductId = "9P2WJBVQMW4J";
    public const string StoreUrl = "https://apps.microsoft.com/detail/" + StoreProductId;

    #endregion

    #region Methods

    /// <summary>Evaluates trial expiration against UTC even when the process stays open overnight.</summary>
    public AppLicense At(DateTimeOffset now) => State == AppLicenseState.Trial
        && (!ExpiresAt.HasValue || ExpiresAt.Value <= now)
            ? this with { State = AppLicenseState.Expired } : this;

    /// <summary>Rounds remaining partial days up so the last active day is displayed as one day.</summary>
    public int DaysRemaining(DateTimeOffset now) => State == AppLicenseState.Trial && ExpiresAt.HasValue
        ? (int)Math.Clamp(Math.Ceiling((ExpiresAt.Value - now).TotalDays), 0, int.MaxValue) : 0;

    #endregion

    #region Properties

    public bool AllowsCommands => State is AppLicenseState.Source or AppLicenseState.Development
        or AppLicenseState.Full or AppLicenseState.Trial or AppLicenseState.LocalTrial
        or AppLicenseState.LocalTrialEnded or AppLicenseState.LocalTrialUnverifiable;

    public string? LocalTrialNotice => State switch
    {
        AppLicenseState.LocalTrialEnded => "Trial.LocalEnded",
        AppLicenseState.LocalTrialUnverifiable => "Trial.LocalUnverifiable",
        _ => null
    };

    #endregion

}
