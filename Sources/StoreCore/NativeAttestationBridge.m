#import "NativeAttestationBridge.h"
#import <CommonCrypto/CommonDigest.h>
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
+ (nullable id)_eraseProvisioningForType:(long long)type account:(nullable id)account;
+ (nullable id)_handleActionName:(NSString *)actionName actionData:(nullable NSData *)actionData account:(nullable id)account type:(long long)type bag:(nullable id)bag;
+ (nullable id)handleResponse:(NSURLResponse *)response type:(long long)type bag:(nullable id)bag account:(nullable id)account;
+ (BOOL)handleResponse:(NSURLResponse *)response account:(nullable id)account type:(long long)type bag:(nullable id)bag;
@end

@protocol IPADLOSS_AMSAnisetteProvisionTask <NSObject>
@optional
- (nullable instancetype)initWithData:(NSData *)data type:(long long)type account:(nullable id)account bag:(nullable id)bag;
- (nullable id)performProvisioning;
@end

@protocol IPADLOSS_AMSURLAction <NSObject>
@optional
@property (nonatomic, readonly, nullable) NSError *error;
@property (nonatomic, readonly) long long actionType;
@end

@protocol IPADLOSS_AMSBag <NSObject>
@optional
+ (nullable id)bagForProfile:(NSString *)profile profileVersion:(NSString *)version;
@end

@protocol IPADLOSS_AMSBagFrozenDataSourceBuilder <NSObject>
@optional
- (void)setData:(NSDictionary *)data;
- (void)setProfile:(NSString *)profile;
- (void)setProfileVersion:(NSString *)profileVersion;
- (void)setExpirationDate:(NSDate *)expirationDate;
- (nullable id)createFrozenBag;
@end

@protocol IPADLOSS_ACAccountStore <NSObject>
@optional
+ (nullable id)ams_sharedAccountStore;
- (nullable id)ams_activeiTunesAccount;
- (nullable id)ams_localiTunesAccount;
@end

@protocol IPADLOSS_ACAccount <NSObject>
@optional
- (nullable NSNumber *)ams_DSID;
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

@protocol IPADLOSS_AKDevice <NSObject>
@optional
+ (nullable id)currentDevice;
@property (nonatomic, copy, nullable) NSString *serverFriendlyDescription;
@property (nonatomic, copy, nullable) NSString *uniqueDeviceIdentifier;
@property (nonatomic, copy, nullable) NSString *localUserUUID;
@property (nonatomic, readonly, nullable) NSString *serialNumber;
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
        dlopen("/System/Library/Frameworks/Accounts.framework/Accounts", RTLD_NOW);
        void *ams = dlopen("/System/Library/PrivateFrameworks/AppleMediaServices.framework/AppleMediaServices", RTLD_NOW);
        gAMSLoaded = (ams != NULL || NSClassFromString(@"AMSAnisette") != Nil);

        void *ak = dlopen("/System/Library/PrivateFrameworks/AuthKit.framework/AuthKit", RTLD_NOW);
        gAuthKitLoaded = (ak != NULL || NSClassFromString(@"AKAnisetteProvisioningController") != Nil);
    });
}

static NSString *sha256HexString(NSString *input) {
    NSData *data = [input dataUsingEncoding:NSUTF8StringEncoding];
    if (data.length == 0) return @"";
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(data.bytes, (CC_LONG)data.length, digest);
    NSMutableString *hex = [NSMutableString stringWithCapacity:CC_SHA256_DIGEST_LENGTH * 2];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) {
        [hex appendFormat:@"%02x", digest[i]];
    }
    return [hex copy];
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
        return [promise resultWithTimeout:15.0 error:error];
    }
    if ([promise respondsToSelector:@selector(resultWithError:)]) {
        return [promise resultWithError:error];
    }
    return nil;
}

static id _Nullable createProvisioningAMSBag(NSString * _Nullable finishURL, NSString * _Nullable syncURL) {
    NSString *effectiveFinish = (finishURL.length > 0) ? finishURL : @"https://auth.itunes.apple.com/auth/v1/otp/1.5/finish";
    NSString *effectiveSync = (syncURL.length > 0) ? syncURL : @"https://auth.itunes.apple.com/auth/v1/otp/1.5/sync";

    @try {
        Class builderCls = NSClassFromString(@"AMSBagFrozenDataSourceBuilder");
        if (builderCls) {
            id<IPADLOSS_AMSBagFrozenDataSourceBuilder> builder = [[builderCls alloc] init];
            if ([builder respondsToSelector:@selector(setData:)] &&
                [builder respondsToSelector:@selector(createFrozenBag)]) {
                NSDictionary *bagData = @{
                    @"amd-finish-provisioning": effectiveFinish,
                    @"amd-sync-machine": effectiveSync,
                    @"anisette-amd-domains": @[@".apple.com", @".itunes.apple.com", @"auth.itunes.apple.com"],
                    @"anisette-md-domains": @[@".apple.com", @".itunes.apple.com", @"auth.itunes.apple.com"]
                };
                [builder setData:bagData];
                if ([builder respondsToSelector:@selector(setProfile:)]) {
                    [builder setProfile:@"AMSAnisette"];
                }
                if ([builder respondsToSelector:@selector(setProfileVersion:)]) {
                    [builder setProfileVersion:@"1"];
                }
                if ([builder respondsToSelector:@selector(setExpirationDate:)]) {
                    [builder setExpirationDate:[NSDate dateWithTimeIntervalSinceNow:3600]];
                }
                id frozen = [builder createFrozenBag];
                if (frozen) return frozen;
            }
        }
    } @catch (NSException *ex) {
        (void)ex;
    }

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

static id _Nullable resolveAMSiTunesAccount(void) {
    @try {
        Class storeCls = NSClassFromString(@"ACAccountStore");
        if (!storeCls) return nil;
        id<IPADLOSS_ACAccountStore> store = nil;
        if ([storeCls respondsToSelector:@selector(ams_sharedAccountStore)]) {
            store = [(id<IPADLOSS_ACAccountStore>)storeCls ams_sharedAccountStore];
        } else {
            store = [[storeCls alloc] init];
        }
        if (!store) return nil;

        if ([store respondsToSelector:@selector(ams_activeiTunesAccount)]) {
            id active = [store ams_activeiTunesAccount];
            if (active) return active;
        }
        if ([store respondsToSelector:@selector(ams_localiTunesAccount)]) {
            id local = [store ams_localiTunesAccount];
            if (local) return local;
        }
    } @catch (NSException *ex) {
        (void)ex;
    }
    return nil;
}

static void appendDeviceMetadataHeaders(NSMutableDictionary<NSString *, NSString *> *dict) {
    NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
    fmt.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    fmt.timeZone = [NSTimeZone timeZoneWithAbbreviation:@"UTC"];
    fmt.dateFormat = @"yyyy-MM-dd'T'HH:mm:ss'Z'";
    if (!dict[@"X-Apple-I-Client-Time"]) {
        dict[@"X-Apple-I-Client-Time"] = [fmt stringFromDate:[NSDate date]];
    }
    if (!dict[@"X-Apple-I-TimeZone"]) {
        dict[@"X-Apple-I-TimeZone"] = [[NSTimeZone localTimeZone] abbreviation] ?: @"UTC";
    }
    if (!dict[@"X-Apple-Locale"]) {
        dict[@"X-Apple-Locale"] = @"en_US";
    }

    @try {
        Class akDevCls = NSClassFromString(@"AKDevice");
        if (akDevCls && [akDevCls respondsToSelector:@selector(currentDevice)]) {
            id<IPADLOSS_AKDevice> dev = [(id<IPADLOSS_AKDevice>)akDevCls currentDevice];
            if (dev) {
                if (!dict[@"X-MMe-Client-Info"] && [dev respondsToSelector:@selector(serverFriendlyDescription)]) {
                    NSString *desc = dev.serverFriendlyDescription;
                    if (desc.length > 0) dict[@"X-MMe-Client-Info"] = desc;
                }
                NSString *udid = nil;
                if ([dev respondsToSelector:@selector(uniqueDeviceIdentifier)]) {
                    udid = dev.uniqueDeviceIdentifier;
                    if (!dict[@"X-Mme-Device-Id"] && udid.length > 0) {
                        dict[@"X-Mme-Device-Id"] = udid;
                    }
                }
                if (!dict[@"X-Apple-I-MD-LU"]) {
                    NSString *luSeed = nil;
                    if ([dev respondsToSelector:@selector(localUserUUID)]) {
                        luSeed = dev.localUserUUID;
                    }
                    if (luSeed.length == 0) {
                        luSeed = udid;
                    }
                    if (luSeed.length > 0) {
                        dict[@"X-Apple-I-MD-LU"] = sha256HexString(luSeed);
                    }
                }
                if (!dict[@"X-Apple-I-SRL-NO"] && [dev respondsToSelector:@selector(serialNumber)]) {
                    NSString *sn = dev.serialNumber;
                    dict[@"X-Apple-I-SRL-NO"] = (sn.length > 0) ? sn : @"0";
                }
            }
        }
    } @catch (NSException *ex) {
        (void)ex;
    }
}

static NSDictionary<NSString *, NSString *> *fetchAMSHeaders(NSURLRequest *request, id _Nullable account, long long type, NSError **outError) {
    NSMutableDictionary<NSString *, NSString *> *collected = [NSMutableDictionary dictionary];
    Class anisetteCls = NSClassFromString(@"AMSAnisette");
    if (!anisetteCls) return collected;

    // 1. Direct internal call: +[AMSAnisette _headersForRequest:account:type:]
    //    For type 2 (Store AMD), AMSAnisette always maps _accountIDForType:2 -> -1 (0xFFFFFFFFFFFFFFFF).
    if ([anisetteCls respondsToSelector:@selector(_headersForRequest:account:type:)]) {
        NSError *err = nil;
        id raw = [(id<IPADLOSS_AMSAnisette>)anisetteCls _headersForRequest:request account:account type:type];
        id result = resolvePromise(raw, &err);
        if ([result isKindOfClass:[NSDictionary class]]) {
            [(NSDictionary *)result enumerateKeysAndObjectsUsingBlock:^(id key, id obj, BOOL *stop) {
                if ([key isKindOfClass:[NSString class]] && [obj isKindOfClass:[NSString class]]) {
                    collected[(NSString *)key] = (NSString *)obj;
                }
            }];
        } else if (err && outError) {
            *outError = err;
        }
    }

    // 2. Bag-aware call with frozen AMSBag allowing apple.com / itunes.apple.com domains
    if (collected.count == 0 && [anisetteCls respondsToSelector:@selector(headersForRequest:account:type:bag:)]) {
        NSError *err = nil;
        id bag = createProvisioningAMSBag(nil, nil);
        id promise = [(id<IPADLOSS_AMSAnisette>)anisetteCls headersForRequest:request account:account type:type bag:bag];
        id result = resolvePromise(promise, &err);
        if ([result isKindOfClass:[NSDictionary class]]) {
            [(NSDictionary *)result enumerateKeysAndObjectsUsingBlock:^(id key, id obj, BOOL *stop) {
                if ([key isKindOfClass:[NSString class]] && [obj isKindOfClass:[NSString class]]) {
                    collected[(NSString *)key] = (NSString *)obj;
                }
            }];
        } else if (err && outError) {
            *outError = err;
        }
    }

    return collected;
}

static NSString *formatDetailedError(NSError * _Nullable err, NSString *fallback) {
    if (!err) return fallback;
    NSString *desc = err.localizedDescription ?: fallback;
    NSString *reason = err.localizedFailureReason;
    if (reason.length > 0 && ![reason isEqualToString:desc]) {
        return [NSString stringWithFormat:@"%@ (%@) [%@:%ld]", desc, reason, err.domain, (long)err.code];
    }
    return [NSString stringWithFormat:@"%@ [%@:%ld]", desc, err.domain, (long)err.code];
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

+ (NSDictionary<NSString *, NSString *> *)storeAMDHeadersForRequest:(NSURLRequest *)request
                                                              error:(NSError * _Nullable * _Nullable)error {
    ensureFrameworksLoaded();
    NSMutableDictionary<NSString *, NSString *> *collected = [NSMutableDictionary dictionary];
    NSError *lastError = nil;

    @try {
        // Type 2 uses account: nil (maps to Store slot -1 = 0xFFFFFFFFFFFFFFFF inside AMSAnisette)
        NSDictionary<NSString *, NSString *> *ams2 = fetchAMSHeaders(request, nil, 2, &lastError);
        if (ams2.count == 0) {
            id account = resolveAMSiTunesAccount();
            if (account) {
                ams2 = fetchAMSHeaders(request, account, 2, &lastError);
            }
        }
        if (ams2[@"X-Apple-AMD"].length > 0 && ams2[@"X-Apple-AMD-M"].length > 0) {
            collected[@"X-Apple-AMD"] = ams2[@"X-Apple-AMD"];
            collected[@"X-Apple-AMD-M"] = ams2[@"X-Apple-AMD-M"];
        }
    } @catch (NSException *exception) {
        lastError = [NSError errorWithDomain:@"IPADLOSSNativeAttestation"
                                        code:-10
                                    userInfo:@{NSLocalizedDescriptionKey: exception.reason ?: @"AMSAnisette Type-2 threw an exception"}];
    }

    if (collected.count == 0 && error && lastError) {
        *error = lastError;
    }
    return [collected copy];
}

+ (NSDictionary<NSString *, NSString *> *)machineAnisetteHeadersStrippingMD:(BOOL)stripMD
                                                                      error:(NSError * _Nullable * _Nullable)error {
    ensureFrameworksLoaded();
    NSMutableDictionary<NSString *, NSString *> *collected = [NSMutableDictionary dictionary];
    NSError *lastError = nil;

    if (!stripMD) {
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
                    }
                    if (mid.length > 0) {
                        collected[@"X-Apple-AMD-M"] = mid;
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

    appendDeviceMetadataHeaders(collected);

    if (collected.count == 0 && error && lastError) {
        *error = lastError;
    }
    return [collected copy];
}

+ (NSDictionary<NSString *, NSString *> *)attestationHeadersForRequest:(NSURLRequest *)request
                                                                 error:(NSError * _Nullable * _Nullable)error {
    NSDictionary<NSString *, NSString *> *amd = [self storeAMDHeadersForRequest:request error:nil];
    if (amd.count > 0) {
        return amd;
    }
    return [self machineAnisetteHeadersStrippingMD:NO error:error];
}

+ (BOOL)provisionStoreAnisetteWithActionName:(NSString *)actionName
                            actionDataBase64:(nullable NSString *)actionDataBase64
                                   finishURL:(NSString *)finishURL
                                     syncURL:(NSString *)syncURL
                                       error:(NSError * _Nullable * _Nullable)error {
    ensureFrameworksLoaded();
    NSString *trimmedAction = [[actionName stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] uppercaseString];
    if (trimmedAction.length == 0) {
        return NO;
    }

    @try {
        Class anisetteCls = NSClassFromString(@"AMSAnisette");
        id bag = createProvisioningAMSBag(finishURL, syncURL);

        if ([trimmedAction isEqualToString:@"RP"]) {
            if (anisetteCls && [anisetteCls respondsToSelector:@selector(_eraseProvisioningForType:account:)]) {
                [(id<IPADLOSS_AMSAnisette>)anisetteCls _eraseProvisioningForType:2 account:nil];
            }
            return YES;
        }

        NSData *actionData = nil;
        if (actionDataBase64.length > 0) {
            actionData = [[NSData alloc] initWithBase64EncodedString:actionDataBase64 options:NSDataBase64DecodingIgnoreUnknownCharacters];
        }

        // Preferred for SP: directly run AMSAnisetteProvisionTask with type: 2, account: nil, frozen bag
        if ([trimmedAction isEqualToString:@"SP"] && actionData.length > 0) {
            Class taskCls = NSClassFromString(@"AMSAnisetteProvisionTask");
            if (taskCls) {
                id<IPADLOSS_AMSAnisetteProvisionTask> task = [[taskCls alloc] initWithData:actionData type:2 account:nil bag:bag];
                if (task && [task respondsToSelector:@selector(performProvisioning)]) {
                    NSError *provErr = nil;
                    id promise = [task performProvisioning];
                    id result = resolvePromise(promise, &provErr);
                    if (provErr) {
                        if (error) *error = provErr;
                        return NO;
                    }
                    if ([result isKindOfClass:[NSNumber class]]) {
                        return [(NSNumber *)result boolValue];
                    }
                    return (result != nil);
                }
            }
        }

        // General fallback (SP / SM): +[AMSAnisette _handleActionName:actionData:account:type:bag:]
        if (anisetteCls && [anisetteCls respondsToSelector:@selector(_handleActionName:actionData:account:type:bag:)]) {
            id<IPADLOSS_AMSURLAction> urlAction = [(id<IPADLOSS_AMSAnisette>)anisetteCls _handleActionName:trimmedAction
                                                                                                actionData:actionData
                                                                                                   account:nil
                                                                                                      type:2
                                                                                                       bag:bag];
            if (urlAction && [urlAction respondsToSelector:@selector(error)] && urlAction.error != nil) {
                if (error) *error = urlAction.error;
                return NO;
            }
            return (urlAction != nil);
        }
    } @catch (NSException *exception) {
        if (error) {
            *error = [NSError errorWithDomain:@"IPADLOSSNativeAttestation"
                                         code:-14
                                     userInfo:@{NSLocalizedDescriptionKey: exception.reason ?: @"Store provisioning threw an exception"}];
        }
    }
    return NO;
}

+ (BOOL)handleAMDResponse:(NSURLResponse *)response
                    error:(NSError * _Nullable * _Nullable)error {
    ensureFrameworksLoaded();
    @try {
        Class anisetteCls = NSClassFromString(@"AMSAnisette");
        if (!anisetteCls) {
            return NO;
        }
        id bag = createProvisioningAMSBag(nil, nil);
        id account = resolveAMSiTunesAccount();

        if ([anisetteCls respondsToSelector:@selector(handleResponse:type:bag:account:)]) {
            NSError *err = nil;
            id promise = [(id<IPADLOSS_AMSAnisette>)anisetteCls handleResponse:response type:2 bag:bag account:account];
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
            return [(id<IPADLOSS_AMSAnisette>)anisetteCls handleResponse:response account:account type:2 bag:bag];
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

        uint64_t effectiveDSID = dsid;
        if (effectiveDSID == 0) {
            id<IPADLOSS_ACAccount> acct = resolveAMSiTunesAccount();
            if (acct && [acct respondsToSelector:@selector(ams_DSID)]) {
                effectiveDSID = [[acct ams_DSID] unsignedLongLongValue];
            }
        }

        NSNumber *accountID = @(effectiveDSID);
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
    BOOL hasProvTask = (NSClassFromString(@"AMSAnisetteProvisionTask") != Nil);
    [lines addObject:[NSString stringWithFormat:@"AMS: %@ | AuthKit: %@ | ProvTask: %@",
                      gAMSLoaded ? @"YES" : @"NO",
                      gAuthKitLoaded ? @"YES" : @"NO",
                      hasProvTask ? @"YES" : @"NO"]];

    id<IPADLOSS_ACAccount> acct = resolveAMSiTunesAccount();
    uint64_t acctDSID = (acct && [acct respondsToSelector:@selector(ams_DSID)]) ? [[acct ams_DSID] unsignedLongLongValue] : 0;
    [lines addObject:[NSString stringWithFormat:@"iTunes ACAccount: %@ (DSID %@)", acct ? @"FOUND" : @"NONE", acctDSID > 0 ? @"present" : @"0"]];

    NSURL *probeURL = [NSURL URLWithString:@"https://auth.itunes.apple.com/auth/v1/native"];
    NSURLRequest *req = [NSURLRequest requestWithURL:probeURL];

    NSError *err2 = nil;
    NSDictionary<NSString *, NSString *> *ams2 = [self storeAMDHeadersForRequest:req error:&err2];
    if (ams2.count > 0) {
        NSArray *keys = [[ams2 allKeys] sortedArrayUsingSelector:@selector(compare:)];
        [lines addObject:[NSString stringWithFormat:@"AMS Type-2 OK: %@", [keys componentsJoinedByString:@", "]]];
    } else {
        [lines addObject:[NSString stringWithFormat:@"AMS Type-2: %@", formatDetailedError(err2, @"not provisioned yet (will provision on login)")]];
    }

    NSError *machErr = nil;
    NSDictionary<NSString *, NSString *> *mach = [self machineAnisetteHeadersStrippingMD:NO error:&machErr];
    if (mach.count > 0) {
        NSArray *keys = [[mach allKeys] sortedArrayUsingSelector:@selector(compare:)];
        [lines addObject:[NSString stringWithFormat:@"Machine Headers (%lu): %@", (unsigned long)keys.count, [keys componentsJoinedByString:@", "]]];
    } else {
        [lines addObject:[NSString stringWithFormat:@"Machine Headers: %@", formatDetailedError(machErr, @"empty")]];
    }

    NSError *kbErr = nil;
    NSData *kb = [self keybagSyncDataForDSID:acctDSID error:&kbErr];
    if (kb.length > 0) {
        [lines addObject:[NSString stringWithFormat:@"AMSKeybag OK (%lu B)", (unsigned long)kb.length]];
    } else {
        [lines addObject:[NSString stringWithFormat:@"AMSKeybag: %@", formatDetailedError(kbErr, @"unavailable")]];
    }

    return [lines componentsJoinedByString:@"\n"];
}

@end
