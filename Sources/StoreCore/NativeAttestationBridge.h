#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Dynamically loads iOS's built-in AppleMediaServices and AuthKit frameworks at runtime
/// to request native device attestation headers (X-Apple-AMD / X-Apple-AMD-M), complete
/// Store Type-2 provisioning (RP -> SP), and generate FairPlay keybag sync data (kbsync)
/// when installed with TrollStore entitlements.
@interface IPADLOSSNativeAttestation : NSObject

+ (BOOL)isAppleMediaServicesLoaded;
+ (BOOL)isAuthKitLoaded;

/// Returns genuine AppleMediaServices Type-2 Store AMD headers (`X-Apple-AMD`, `X-Apple-AMD-M`)
/// when the device's Type-2 Store ADI slot is provisioned, or an empty dictionary otherwise.
+ (NSDictionary<NSString *, NSString *> *)storeAMDHeadersForRequest:(NSURLRequest *)request
                                                              error:(NSError * _Nullable * _Nullable)error
    NS_SWIFT_NAME(storeAMDHeaders(for:error:));

/// Returns machine Anisette headers from AuthKit + AKDevice (including `X-Apple-I-MD-LU`).
/// When `stripMD` is YES, omits `X-Apple-AMD`, `X-Apple-AMD-M`, and `X-Apple-I-MD-RINFO`
/// for the Apple Store `RP` -> `SP` provisioning retry step.
+ (NSDictionary<NSString *, NSString *> *)machineAnisetteHeadersStrippingMD:(BOOL)stripMD
                                                                      error:(NSError * _Nullable * _Nullable)error
    NS_SWIFT_NAME(machineAnisetteHeaders(strippingMD:error:));

/// Generates Apple Store device attestation headers (Type-2 AMD via AMSAnisette, falling back
/// to AuthKit AKAnisetteProvisioningController + AKDevice metadata).
+ (NSDictionary<NSString *, NSString *> *)attestationHeadersForRequest:(NSURLRequest *)request
                                                                 error:(NSError * _Nullable * _Nullable)error
    NS_SWIFT_NAME(attestationHeaders(for:error:));

/// Handles Apple Store `X-Apple-AMD-Action` (`RP`, `SP`, `SM`) using native `AMSAnisetteProvisionTask`
/// / `AMSAnisette` with an explicit frozen AMSBag containing the Store provisioning endpoints.
+ (BOOL)provisionStoreAnisetteWithActionName:(NSString *)actionName
                            actionDataBase64:(nullable NSString *)actionDataBase64
                                   finishURL:(NSString *)finishURL
                                     syncURL:(NSString *)syncURL
                                       error:(NSError * _Nullable * _Nullable)error
    NS_SWIFT_NAME(provisionStoreAnisette(actionName:actionDataBase64:finishURL:syncURL:));

/// Invokes AMSAnisette response handling for `X-Apple-AMD-Action` (RP / SP / SM) provisioning.
+ (BOOL)handleAMDResponse:(NSURLResponse *)response
                    error:(NSError * _Nullable * _Nullable)error;

/// Generates FairPlay `kbsync` bytes via `AMSKeybag` for `ent/download`.
+ (nullable NSData *)keybagSyncDataForDSID:(uint64_t)dsid
                                     error:(NSError * _Nullable * _Nullable)error;

/// Returns a safe, secret-redacted diagnostic summary of on-device attestation readiness.
+ (NSString *)diagnosticSummary;

@end

NS_ASSUME_NONNULL_END
