#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Dynamically loads iOS's built-in AppleMediaServices and AuthKit frameworks at runtime
/// to request native device attestation headers (X-Apple-AMD / X-Apple-AMD-M) and FairPlay
/// keybag sync data (kbsync) when installed with TrollStore entitlements.
@interface IPADLOSSNativeAttestation : NSObject

+ (BOOL)isAppleMediaServicesLoaded;
+ (BOOL)isAuthKitLoaded;

/// Generates Apple Store device attestation headers (Type-2 AMD via AMSAnisette, falling back
/// to Type-1 AMSAnisette and AuthKit AKAnisetteProvisioningController).
+ (NSDictionary<NSString *, NSString *> *)attestationHeadersForRequest:(NSURLRequest *)request
                                                                 error:(NSError * _Nullable * _Nullable)error;

/// Invokes AMSAnisette response handling for `X-Apple-AMD-Action` (RP / SP / S) provisioning.
+ (BOOL)handleAMDResponse:(NSURLResponse *)response
                    error:(NSError * _Nullable * _Nullable)error;

/// Generates FairPlay `kbsync` bytes via `AMSKeybag` for `ent/download`.
+ (nullable NSData *)keybagSyncDataForDSID:(uint64_t)dsid
                                     error:(NSError * _Nullable * _Nullable)error;

/// Returns a safe, secret-redacted diagnostic summary of on-device attestation readiness.
+ (NSString *)diagnosticSummary;

@end

NS_ASSUME_NONNULL_END
