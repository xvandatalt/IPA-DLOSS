#import "NativeAttestationBridge.h"
#import <dlfcn.h>
#import <objc/runtime.h>

@protocol IPADLOSS_AMSPromise <NSObject>
@optional
- (nullable id)resultWithTimeout:(NSTimeInterval)timeout error:(NSError * _Nullable * _Nullable)error;
- (nullable id)resultWithError:(NSError * _Nullable * _Nullable)error;
@end

@protocol IPADLOSS_AMSAnisette <NSObject>
@optional
+ (nullable id)createBagForSubProfile;
+ (nullable id)headersForRequest:(NSURLRequest *)request account:(nullable id)account type:(long long)type bag:(nullable id)bag;
+ (nullable id)_headersForRequest:(NSURLRequest *)request account:(nullable id)account type:(long long)type;
+ (nullable id)handleResponse:(NSURLResponse *)response type:(long long)type bag:(nullable id)bag account:(nullable id)account;
+ (BOOL)handleResponse:(NSURLResponse *)response account:(nullable id)account type:(long long)type bag:(nullable id)bag;
@end

@protocol IPADLOSS_AMSBag <NSObject>
@optional
+ (nullable id)bagForProfile:(NSString *)profile profileVersion:(NSString *)version;
@end

@protocol IPADLOSS_AMSKeybag <NSObject>
@optional
+ (nullable id)sharedInstance;
- (nullable NSData *)keybagSyncDataWithAccountID:(NSNumber *)accountID transactionType:(unsigned int)type error:(NSError * _Nullable * _Nullable)error;
- (nullable NSData *)keybagSyncData:(NSNumber *)accountID transactionType:(unsigned int)type outError:(NSError * _Nullable * _Nullable)error;
- (nullable NSData *)kybsyncData:(NSNumber *)accountID transationType:(unsigned int)type error:(NSError * _Nullable * _Nullable)error;
@end

@protocol IPADLOSS_AKAnisetteData <NSObject>
@optional
@property (nonatomic, readonly, nullable) NSString *machineID;
@property (nonatomic, readonly, nullable) NSString *oneTimePassword;
@property (nonatomic, readonly) uint64_t routingInfo;
@end

@protocol IPADLOSS_AKAnisetteController <NSObject>
@optional
- (nullable id)fetchAnisetteDataAndProvisionIfNecessary:(BOOL)provision error:(NSError * _Nullable * _Nullable)error;
- (nullable id)anisetteDataWithError:(NSError * _Nullable * _Nullable)error;
@end

static BOOL gAMSLoaded = NO;
static BOOL gAuthKitLoaded = NO;

static void ensureFrameworksLoaded(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        void *ams = dlopen("/System/Library/PrivateFrameworks/AppleMediaServices.framework/AppleMediaServices", RTLD_NOW);
        gAMSLoaded = (ams != NULL || NSClassFromString(@"AMSAnisette") != Nil);

        void *ak = dlopen("/System/Library/PrivateFrameworks/AuthKit.framework/AuthKit", RTLD_NOW);
        gAuthKitLoaded = (ak != NULL || NSClassFromString(@"AKAnisetteProvisioningController") != Nil);
    });
}

static id _Nullable resolvePromise(id _Nullable promiseObj, NSError * _Nullable * _Nullable error) {
    if (!promiseObj) {
        return nil;
    }
    if ([promiseObj isKindOfClass:[NSDictionary class]] || [promiseObj isKindOfClass:[NSNumber class]]) {
        return promiseObj;
    }
    id<IPADLOSS_AMSPromise> promise = promiseObj;
    if ([promise respondsToSelector:@selector(resultWithTimeout:error:)]) {
        return [promise resultWithTimeout:10.0 error:error];
    }
    if ([promise respondsToSelector:@selector(resultWithError:)]) {
        return [promise resultWithError:error];
    }
    return nil;
}

static id _Nullable createDefaultAMSBag(void) {
    Class anisetteCls = NSClassFromString(@"AMSAnisette");
    if (anisetteCls && [anisetteCls respondsToSelector:@selector(createBagForSubProfile)]) {
        id bag = [(id<IPADLOSS_AMSAnisette>)anisetteCls createBagForSubProfile];
        if (bag) return bag;
    }
    Class bagCls = NSClassFromString(@"AMSBag");
    if (bagCls && [bagCls respondsToSelector:@selector(bagForProfile:profileVersion:)]) {
        return [(id<IPADLOSS_AMSBag>)bagCls bagForProfile:@"AppStore" profileVersion:@"1"];
    }
    return nil;
}

@implementation IPADLOSSNativeAttestation

+ (BOOL)isAppleMediaServicesLoaded {
    ensureFrameworksLoaded();
    return gAMSLoaded;
}

+ (BOOL)isAuthKitLoaded {
    ensureFrameworksLoaded();
    return gAuthKitLoaded;
}

+ (NSDictionary<NSString *, NSString *> *)attestationHeadersForRequest:(NSURLRequest *)request
                                                                 error:(NSError * _Nullable * _Nullable)error {
    ensureFrameworksLoaded();
    NSMutableDictionary<NSString *, NSString *> *collected = [NSMutableDictionary dictionary];
    NSError *lastError = nil;

    // 1. Primary: AMSAnisette Type-2 (AppleMediaServices Store AMD: X-Apple-AMD / X-Apple-AMD-M)
    @try {
        Class anisetteCls = NSClassFromString(@"AMSAnisette");
        if (anisetteCls) {
            id bag = createDefaultAMSBag();

            // Try direct internal `_headersForRequest:account:type:` first to bypass bag domain gating
            if ([anisetteCls respondsToSelector:@selector(_headersForRequest:account:type:)]) {
                NSError *err = nil;
                id promise = [(id<IPADLOSS_AMSAnisette>)anisetteCls _headersForRequest:request account:nil type:2];
                id result = resolvePromise(promise, &err);
                if ([result isKindOfClass:[NSDictionary class]]) {
                    [(NSDictionary *)result enumerateKeysAndObjectsUsingBlock:^(id key, id obj, BOOL *stop) {
                        if ([key isKindOfClass:[NSString class]] && [obj isKindOfClass:[NSString class]]) {
                            collected[(NSString *)key] = (NSString *)obj;
                        }
                    }];
                } else if (err) {
                    lastError = err;
                }
            }

            // Fallback to public `headersForRequest:account:type:bag:` for Type 2
            if (collected.count == 0 && [anisetteCls respondsToSelector:@selector(headersForRequest:account:type:bag:)]) {
                NSError *err = nil;
                id promise = [(id<IPADLOSS_AMSAnisette>)anisetteCls headersForRequest:request account:nil type:2 bag:bag];
                id result = resolvePromise(promise, &err);
                if ([result isKindOfClass:[NSDictionary class]]) {
                    [(NSDictionary *)result enumerateKeysAndObjectsUsingBlock:^(id key, id obj, BOOL *stop) {
                        if ([key isKindOfClass:[NSString class]] && [obj isKindOfClass:[NSString class]]) {
                            collected[(NSString *)key] = (NSString *)obj;
                        }
                    }];
                } else if (err) {
                    lastError = err;
                }
            }

            // Also attempt Type-1 (General Anisette) if Type-2 returned empty
            if (collected.count == 0 && [anisetteCls respondsToSelector:@selector(_headersForRequest:account:type:)]) {
                NSError *err = nil;
                id promise = [(id<IPADLOSS_AMSAnisette>)anisetteCls _headersForRequest:request account:nil type:1];
                id result = resolvePromise(promise, &err);
                if ([result isKindOfClass:[NSDictionary class]]) {
                    [(NSDictionary *)result enumerateKeysAndObjectsUsingBlock:^(id key, id obj, BOOL *stop) {
                        if ([key isKindOfClass:[NSString class]] && [obj isKindOfClass:[NSString class]]) {
                            collected[(NSString *)key] = (NSString *)obj;
                        }
                    }];
                } else if (err) {
                    lastError = err;
                }
            }
        }
    } @catch (NSException *exception) {
        lastError = [NSError errorWithDomain:@"IPADLOSSNativeAttestation"
                                        code:-10
                                    userInfo:@{NSLocalizedDescriptionKey: exception.reason ?: @"AMSAnisette threw an exception"}];
    }

    // 2. Fallback: AuthKit AKAnisetteProvisioningController (machine anisette)
    if (collected.count == 0) {
        @try {
            Class akCls = NSClassFromString(@"AKAnisetteProvisioningController");
            if (akCls) {
                id<IPADLOSS_AKAnisetteController> controller = [[akCls alloc] init];
                NSError *akErr = nil;
                id<IPADLOSS_AKAnisetteData> data = nil;
                if ([controller respondsToSelector:@selector(fetchAnisetteDataAndProvisionIfNecessary:error:)]) {
                    data = [controller fetchAnisetteDataAndProvisionIfNecessary:YES error:&akErr];
                } else if ([controller respondsToSelector:@selector(anisetteDataWithError:)]) {
                    data = [controller anisetteDataWithError:&akErr];
                }
                if (data) {
                    NSString *otp = [data respondsToSelector:@selector(oneTimePassword)] ? data.oneTimePassword : nil;
                    NSString *mid = [data respondsToSelector:@selector(machineID)] ? data.machineID : nil;
                    uint64_t rinfo = [data respondsToSelector:@selector(routingInfo)] ? data.routingInfo : 0;
                    if (otp.length > 0) {
                        collected[@"X-Apple-AMD"] = otp;
                        collected[@"X-Apple-I-MD"] = otp;
                    }
                    if (mid.length > 0) {
                        collected[@"X-Apple-AMD-M"] = mid;
                        collected[@"X-Apple-I-MD-M"] = mid;
                    }
                    if (rinfo > 0) {
                        collected[@"X-Apple-I-MD-RINFO"] = [NSString stringWithFormat:@"%llu", rinfo];
                    }
                } else if (akErr) {
                    lastError = akErr;
                }
            }
        } @catch (NSException *exception) {
            lastError = [NSError errorWithDomain:@"IPADLOSSNativeAttestation"
                                            code:-11
                                        userInfo:@{NSLocalizedDescriptionKey: exception.reason ?: @"AuthKit threw an exception"}];
        }
    }

    // Map X-Apple-I-MD -> X-Apple-AMD if only I-MD headers were populated
    if (collected[@"X-Apple-I-MD"] && !collected[@"X-Apple-AMD"]) {
        collected[@"X-Apple-AMD"] = collected[@"X-Apple-I-MD"];
    }
    if (collected[@"X-Apple-I-MD-M"] && !collected[@"X-Apple-AMD-M"]) {
        collected[@"X-Apple-AMD-M"] = collected[@"X-Apple-I-MD-M"];
    }

    if (collected.count == 0 && error && lastError) {
        *error = lastError;
    }

    return [collected copy];
}

+ (BOOL)handleAMDResponse:(NSURLResponse *)response
                    error:(NSError * _Nullable * _Nullable)error {
    ensureFrameworksLoaded();
    @try {
        Class anisetteCls = NSClassFromString(@"AMSAnisette");
        if (!anisetteCls) {
            return NO;
        }
        id bag = createDefaultAMSBag();

        if ([anisetteCls respondsToSelector:@selector(handleResponse:type:bag:account:)]) {
            NSError *err = nil;
            id promise = [(id<IPADLOSS_AMSAnisette>)anisetteCls handleResponse:response type:2 bag:bag account:nil];
            id result = resolvePromise(promise, &err);
            if (err && error) {
                *error = err;
            }
            if ([result isKindOfClass:[NSNumber class]]) {
                return [(NSNumber *)result boolValue];
            }
            return (err == nil);
        }

        if ([anisetteCls respondsToSelector:@selector(handleResponse:account:type:bag:)]) {
            return [(id<IPADLOSS_AMSAnisette>)anisetteCls handleResponse:response account:nil type:2 bag:bag];
        }
    } @catch (NSException *exception) {
        if (error) {
            *error = [NSError errorWithDomain:@"IPADLOSSNativeAttestation"
                                         code:-12
                                     userInfo:@{NSLocalizedDescriptionKey: exception.reason ?: @"AMSAnisette handleResponse threw an exception"}];
        }
    }
    return NO;
}

+ (nullable NSData *)keybagSyncDataForDSID:(uint64_t)dsid
                                     error:(NSError * _Nullable * _Nullable)error {
    ensureFrameworksLoaded();
    @try {
        Class keybagCls = NSClassFromString(@"AMSKeybag");
        if (!keybagCls || ![keybagCls respondsToSelector:@selector(sharedInstance)]) {
            return nil;
        }
        id<IPADLOSS_AMSKeybag> keybag = [(id<IPADLOSS_AMSKeybag>)keybagCls sharedInstance];
        if (!keybag) {
            return nil;
        }

        NSNumber *accountID = @(dsid);
        if ([keybag respondsToSelector:@selector(keybagSyncDataWithAccountID:transactionType:error:)]) {
            return [keybag keybagSyncDataWithAccountID:accountID transactionType:1 error:error];
        }
        if ([keybag respondsToSelector:@selector(keybagSyncData:transactionType:outError:)]) {
            return [keybag keybagSyncData:accountID transactionType:1 outError:error];
        }
        if ([keybag respondsToSelector:@selector(kybsyncData:transationType:error:)]) {
            return [keybag kybsyncData:accountID transationType:1 error:error];
        }
    } @catch (NSException *exception) {
        if (error) {
            *error = [NSError errorWithDomain:@"IPADLOSSNativeAttestation"
                                         code:-13
                                     userInfo:@{NSLocalizedDescriptionKey: exception.reason ?: @"AMSKeybag threw an exception"}];
        }
    }
    return nil;
}

+ (NSString *)diagnosticSummary {
    ensureFrameworksLoaded();
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    [lines addObject:[NSString stringWithFormat:@"AMS: %@ | AuthKit: %@", gAMSLoaded ? @"YES" : @"NO", gAuthKitLoaded ? @"YES" : @"NO"]];

    NSURL *probeURL = [NSURL URLWithString:@"https://auth.itunes.apple.com/auth/v1/native/fast/"];
    NSURLRequest *req = [NSURLRequest requestWithURL:probeURL];

    // 1. Check AMSAnisette Type-2 directly
    @try {
        Class anisetteCls = NSClassFromString(@"AMSAnisette");
        if (anisetteCls && [anisetteCls respondsToSelector:@selector(_headersForRequest:account:type:)]) {
            NSError *err2 = nil;
            id p2 = [(id<IPADLOSS_AMSAnisette>)anisetteCls _headersForRequest:req account:nil type:2];
            id r2 = resolvePromise(p2, &err2);
            if ([r2 isKindOfClass:[NSDictionary class]] && [(NSDictionary *)r2 count] > 0) {
                NSArray *keys = [[(NSDictionary *)r2 allKeys] sortedArrayUsingSelector:@selector(compare:)];
                [lines addObject:[NSString stringWithFormat:@"AMS Type-2 OK: %@", [keys componentsJoinedByString:@", "]]];
            } else {
                [lines addObject:[NSString stringWithFormat:@"AMS Type-2: %@", err2.localizedDescription ?: @"empty"]];
            }
        }
    } @catch (NSException *ex) {
        [lines addObject:[NSString stringWithFormat:@"AMS Type-2 ex: %@", ex.reason]];
    }

    // 2. Check AuthKit AKAnisette directly
    @try {
        Class akCls = NSClassFromString(@"AKAnisetteProvisioningController");
        if (akCls) {
            id<IPADLOSS_AKAnisetteController> ctrl = [[akCls alloc] init];
            NSError *akErr = nil;
            id<IPADLOSS_AKAnisetteData> akData = [ctrl respondsToSelector:@selector(fetchAnisetteDataAndProvisionIfNecessary:error:)]
                ? [ctrl fetchAnisetteDataAndProvisionIfNecessary:YES error:&akErr]
                : nil;
            if (akData && [akData respondsToSelector:@selector(machineID)] && akData.machineID.length > 0) {
                [lines addObject:@"AuthKit Anisette OK (MID + OTP)"];
            } else {
                [lines addObject:[NSString stringWithFormat:@"AuthKit: %@", akErr.localizedDescription ?: @"empty"]];
            }
        }
    } @catch (NSException *ex) {
        [lines addObject:[NSString stringWithFormat:@"AuthKit ex: %@", ex.reason]];
    }

    // 3. Check AMSKeybag kbsync (using machine DSID -2 / 0xFFFFFFFFFFFFFFFE)
    NSError *kbErr = nil;
    NSData *kb = [self keybagSyncDataForDSID:0xFFFFFFFFFFFFFFFEULL error:&kbErr];
    if (kb.length > 0) {
        [lines addObject:[NSString stringWithFormat:@"AMSKeybag OK (%lu B)", (unsigned long)kb.length]];
    } else {
        [lines addObject:[NSString stringWithFormat:@"AMSKeybag: %@", kbErr.localizedDescription ?: @"unavailable"]];
    }

    return [lines componentsJoinedByString:@"\n"];
}

@end
