#import <Foundation/Foundation.h>
#import <Capacitor/Capacitor.h>

CAP_PLUGIN(ExternalPlayerPlugin, "ExternalPlayer",
           CAP_PLUGIN_METHOD(detectPlayers, CAPPluginReturnPromise);
           CAP_PLUGIN_METHOD(launchExternalPlayer, CAPPluginReturnPromise);
           CAP_PLUGIN_METHOD(listPlayers, CAPPluginReturnPromise);
           CAP_PLUGIN_METHOD(openVideo, CAPPluginReturnPromise);
)
