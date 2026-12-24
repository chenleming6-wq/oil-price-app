package com.example.oilprice;

import android.Manifest;
import android.annotation.SuppressLint;
import android.annotation.TargetApi;
import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.graphics.Color;
import android.graphics.drawable.GradientDrawable;
import android.location.Location;
import android.location.LocationListener;
import android.location.LocationManager;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.Window;
import android.webkit.GeolocationPermissions;
import android.webkit.JavascriptInterface;
import android.webkit.RenderProcessGoneDetail;
import android.webkit.ValueCallback;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceError;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.Button;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.TextView;
import android.widget.Toast;

import java.io.IOException;
import java.io.InputStream;
import java.util.HashMap;
import java.util.Locale;

/**
 * 安卓端入口：原生 WebView 壳，加载内置的油价查询页面（assets/prototype.html）。
 * 启动策略：先显示原生加载画面，首帧绘制后再创建 WebView 并延迟加载页面，避免冷启动阻塞导致
 * 黑屏 / 无响应（ANR）；加载失败、超时或渲染进程异常时给出原生兜底页（重新加载 / 兼容模式）。
 */
public class MainActivity extends Activity {
    private static final String TAG = "OilPrice";
    private static final String APP_HOST = "appassets.androidplatform.net";
    private static final String START_URL = "https://" + APP_HOST + "/assets/prototype.html";
    private static final int REQ_LOCATION = 1001;
    /** 页面首帧提交超时（毫秒）：超时后显示兜底页，允许重新加载或切换兼容模式（软件渲染） */
    private static final long COMMIT_TIMEOUT_MS = 12000;

    private FrameLayout root;
    private WebView webView;
    private View loadingView;
    private TextView loadingSub;
    private View fallbackView;
    private TextView fallbackTitle;
    private TextView fallbackDesc;
    private Button compatButton;

    private boolean pageVisible = false;
    private boolean softwareMode = false;
    private boolean destroyed = false;
    private boolean pendingLocateAfterPermission = false;
    private GeolocationPermissions.Callback pendingGeoCallback;
    private String pendingGeoOrigin;

    private final Handler handler = new Handler(Looper.getMainLooper());
    private Runnable locateTimeout;

    private final Runnable commitTimeout = new Runnable() {
        @Override
        public void run() {
            if (!pageVisible && !destroyed && !isFinishing()) {
                Log.w(TAG, "page commit timeout after " + COMMIT_TIMEOUT_MS + "ms");
                showFallback("页面加载超时",
                        "系统 WebView 渲染较慢或被当前设备限制。\n可以点「重新加载」重试，或点「兼容模式」改用软件渲染。",
                        true);
            }
        }
    };

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        root = new FrameLayout(this);
        root.setBackgroundColor(Color.BLACK);
        setContentView(root);
        buildOverlays();
        applySystemBars(false);
        // 先绘制原生加载画面（首帧），再创建 WebView：避免 onCreate 中同步初始化 WebView 卡住主线程
        root.post(new Runnable() {
            @Override
            public void run() {
                root.postDelayed(new Runnable() {
                    @Override
                    public void run() {
                        createWebView();
                    }
                }, 80);
            }
        });
    }

    /** 原生加载画面 + 异常兜底页（盖在 WebView 之上） */
    private void buildOverlays() {
        // ---- 加载中 ----
        LinearLayout loading = new LinearLayout(this);
        loading.setOrientation(LinearLayout.VERTICAL);
        loading.setGravity(Gravity.CENTER);
        loading.setBackgroundColor(Color.BLACK);
        loading.setClickable(true);

        TextView name = new TextView(this);
        name.setText("油价查询");
        name.setTextColor(Color.WHITE);
        name.setTextSize(22);
        name.setGravity(Gravity.CENTER);
        loading.addView(name);

        ProgressBar bar = new ProgressBar(this);
        LinearLayout.LayoutParams bp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        bp.topMargin = dp(20);
        bp.bottomMargin = dp(14);
        loading.addView(bar, bp);

        loadingSub = new TextView(this);
        loadingSub.setText("正在加载页面…");
        loadingSub.setTextColor(0xFF9A9AA0);
        loadingSub.setTextSize(13);
        loadingSub.setGravity(Gravity.CENTER);
        loading.addView(loadingSub);

        loadingView = loading;
        root.addView(loading, new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));

        // ---- 失败 / 超时兜底 ----
        LinearLayout fb = new LinearLayout(this);
        fb.setOrientation(LinearLayout.VERTICAL);
        fb.setGravity(Gravity.CENTER);
        fb.setBackgroundColor(Color.BLACK);
        fb.setPadding(dp(28), dp(28), dp(28), dp(28));
        fb.setClickable(true);

        fallbackTitle = new TextView(this);
        fallbackTitle.setTextColor(Color.WHITE);
        fallbackTitle.setTextSize(18);
        fallbackTitle.setGravity(Gravity.CENTER);
        fb.addView(fallbackTitle);

        fallbackDesc = new TextView(this);
        fallbackDesc.setTextColor(0xFFA0A0A6);
        fallbackDesc.setTextSize(13);
        fallbackDesc.setGravity(Gravity.CENTER);
        fallbackDesc.setLineSpacing(dp(4), 1f);
        LinearLayout.LayoutParams dp1 = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        dp1.topMargin = dp(12);
        fb.addView(fallbackDesc, dp1);

        LinearLayout btns = new LinearLayout(this);
        btns.setOrientation(LinearLayout.HORIZONTAL);
        btns.setGravity(Gravity.CENTER);
        LinearLayout.LayoutParams bp2 = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        bp2.topMargin = dp(24);

        Button retry = new Button(this);
        retry.setText("重新加载");
        retry.setAllCaps(false);
        retry.setTextSize(15);
        retry.setTextColor(0xFF14100A);
        GradientDrawable orange = new GradientDrawable();
        orange.setColor(0xFFFF8A00);
        orange.setCornerRadius(dp(12));
        retry.setBackground(orange);
        retry.setPadding(dp(24), dp(12), dp(24), dp(12));
        retry.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                retryLoad(false);
            }
        });
        btns.addView(retry);

        compatButton = new Button(this);
        compatButton.setText("兼容模式");
        compatButton.setAllCaps(false);
        compatButton.setTextSize(15);
        compatButton.setTextColor(Color.WHITE);
        GradientDrawable gray = new GradientDrawable();
        gray.setColor(0xFF2A2A2C);
        gray.setCornerRadius(dp(12));
        compatButton.setBackground(gray);
        compatButton.setPadding(dp(24), dp(12), dp(24), dp(12));
        LinearLayout.LayoutParams cp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        cp.leftMargin = dp(12);
        compatButton.setOnClickListener(new View.OnClickListener() {
            @Override
            public void onClick(View v) {
                retryLoad(true);
            }
        });
        btns.addView(compatButton, cp);

        fb.addView(btns, bp2);
        fb.setVisibility(View.GONE);
        fallbackView = fb;
        root.addView(fb, new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
    }

    private int dp(int value) {
        return Math.round(value * getResources().getDisplayMetrics().density);
    }

    private void createWebView() {
        if (destroyed || isFinishing() || webView != null) return;
        try {
            WebView wv = new WebView(this);
            webView = wv;
            wv.setBackgroundColor(Color.BLACK);
            configureWebView(wv);
            if (softwareMode) {
                // 兼容模式：软件层渲染，规避部分模拟器 / 云手机 GPU 合成异常
                wv.setLayerType(View.LAYER_TYPE_SOFTWARE, null);
            }
            root.addView(wv, 0, new FrameLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
            pageVisible = false;
            showLoading(softwareMode ? "兼容模式加载中…" : "正在加载页面…");
            handler.removeCallbacks(commitTimeout);
            handler.postDelayed(commitTimeout, COMMIT_TIMEOUT_MS);
            wv.loadUrl(START_URL);
        } catch (Throwable t) {
            Log.e(TAG, "createWebView failed", t);
            webView = null;
            showFallback("无法启动系统 WebView",
                    "当前设备可能缺少或禁用了 Android System WebView / Chrome。\n" + t, false);
        }
    }

    @SuppressLint("SetJavaScriptEnabled")
    private void configureWebView(final WebView wv) {
        WebSettings settings = wv.getSettings();
        settings.setJavaScriptEnabled(true);
        // 仅 debug 包开启 WebView 远程调试（正式 release 包关闭）
        WebView.setWebContentsDebuggingEnabled(
                (getApplicationInfo().flags & android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE) != 0);
        settings.setDomStorageEnabled(true);
        settings.setDatabaseEnabled(true);
        settings.setGeolocationEnabled(true);
        settings.setAllowFileAccess(false);
        settings.setAllowContentAccess(false);
        settings.setSupportZoom(false);
        settings.setBuiltInZoomControls(false);
        settings.setDisplayZoomControls(false);
        settings.setTextZoom(100);
        settings.setCacheMode(WebSettings.LOAD_DEFAULT);
        settings.setUserAgentString(settings.getUserAgentString() + " OilPriceApp/1.0 Android");

        wv.setOverScrollMode(View.OVER_SCROLL_NEVER);
        wv.setVerticalScrollBarEnabled(false);
        wv.setHorizontalScrollBarEnabled(false);
        wv.addJavascriptInterface(new Bridge(), "AndroidBridge");

        wv.setWebViewClient(new WebViewClient() {
            @Override
            public WebResourceResponse shouldInterceptRequest(WebView view, WebResourceRequest request) {
                Uri url = request.getUrl();
                if (url != null && APP_HOST.equals(url.getHost())) {
                    String path = url.getPath();
                    if (path != null && path.startsWith("/assets/")) {
                        String name = path.substring("/assets/".length());
                        try {
                            InputStream stream = getAssets().open(name);
                            String mime = guessMime(name);
                            return new WebResourceResponse(mime, "utf-8", stream);
                        } catch (IOException e) {
                            HashMap<String, String> headers = new HashMap<String, String>();
                            headers.put("Cache-Control", "no-store");
                            return new WebResourceResponse("text/plain", "utf-8", 404, "Not Found", headers, null);
                        }
                    }
                }
                return super.shouldInterceptRequest(view, request);
            }

            @Override
            public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
                Uri uri = request.getUrl();
                if (uri == null) {
                    return false;
                }
                if (APP_HOST.equals(uri.getHost())) {
                    return false;
                }
                openExternal(uri);
                return true;
            }

            @Override
            public void onPageCommitVisible(WebView view, String url) {
                super.onPageCommitVisible(view, url);
                if (view == webView) markPageVisible();
            }

            @Override
            public void onPageFinished(WebView view, String url) {
                super.onPageFinished(view, url);
                if (view != webView) return;
                // 兼容个别不回调 onPageCommitVisible 的 WebView：页面解析完成后稍等再收起加载层
                handler.postDelayed(new Runnable() {
                    @Override
                    public void run() {
                        if (!destroyed && webView != null) markPageVisible();
                    }
                }, 400);
            }

            @Override
            public void onReceivedError(WebView view, WebResourceRequest request, WebResourceError error) {
                super.onReceivedError(view, request, error);
                if (view == webView && request.isForMainFrame()) {
                    Log.e(TAG, "main frame error: " + error.getDescription());
                    showFallback("页面加载失败", String.valueOf(error.getDescription()), true);
                }
            }

            @Override
            public void onReceivedHttpError(WebView view, WebResourceRequest request, WebResourceResponse errorResponse) {
                super.onReceivedHttpError(view, request, errorResponse);
                if (view == webView && request.isForMainFrame() && errorResponse.getStatusCode() >= 400) {
                    showFallback("页面加载失败", "HTTP " + errorResponse.getStatusCode(), true);
                }
            }

            @TargetApi(Build.VERSION_CODES.O)
            @Override
            public boolean onRenderProcessGone(WebView view, RenderProcessGoneDetail detail) {
                Log.e(TAG, "render process gone, crashed=" + detail.didCrash());
                final WebView dead = view;
                if (dead == webView) {
                    webView = null;
                    pageVisible = false;
                    handler.removeCallbacks(commitTimeout);
                    handler.post(new Runnable() {
                        @Override
                        public void run() {
                            detachWebView(dead);
                            showFallback("页面渲染异常",
                                    "系统 WebView 渲染进程意外退出，点击「重新加载」继续。", true);
                        }
                    });
                }
                return true;
            }
        });

        wv.setWebChromeClient(new WebChromeClient() {
            @Override
            public void onGeolocationPermissionsShowPrompt(String origin, GeolocationPermissions.Callback callback) {
                if (hasLocationPermission()) {
                    callback.invoke(origin, true, false);
                    return;
                }
                pendingGeoCallback = callback;
                pendingGeoOrigin = origin;
                requestPermissions(new String[]{
                        Manifest.permission.ACCESS_FINE_LOCATION,
                        Manifest.permission.ACCESS_COARSE_LOCATION
                }, REQ_LOCATION);
            }
        });
    }

    private void markPageVisible() {
        if (pageVisible || destroyed) return;
        pageVisible = true;
        handler.removeCallbacks(commitTimeout);
        if (fallbackView != null) fallbackView.setVisibility(View.GONE);
        if (loadingView != null) loadingView.setVisibility(View.GONE);
    }

    private void showLoading(String sub) {
        if (fallbackView != null) fallbackView.setVisibility(View.GONE);
        if (loadingSub != null && sub != null) loadingSub.setText(sub);
        if (loadingView != null) loadingView.setVisibility(View.VISIBLE);
    }

    private void showFallback(String title, String desc, boolean allowCompat) {
        handler.removeCallbacks(commitTimeout);
        if (loadingView != null) loadingView.setVisibility(View.GONE);
        if (fallbackView == null) return;
        if (fallbackTitle != null) fallbackTitle.setText(title);
        if (fallbackDesc != null) fallbackDesc.setText(desc);
        if (compatButton != null) compatButton.setVisibility(allowCompat ? View.VISIBLE : View.GONE);
        fallbackView.setVisibility(View.VISIBLE);
    }

    private void retryLoad(boolean compat) {
        handler.removeCallbacks(commitTimeout);
        pageVisible = false;
        if (compat) softwareMode = true;
        if (webView != null) {
            WebView old = webView;
            webView = null;
            detachWebView(old);
        }
        showLoading(softwareMode ? "兼容模式加载中…" : "正在加载页面…");
        root.postDelayed(new Runnable() {
            @Override
            public void run() {
                createWebView();
            }
        }, 50);
    }

    private static String guessMime(String name) {
        String lower = name.toLowerCase(Locale.ROOT);
        if (lower.endsWith(".css")) return "text/css";
        if (lower.endsWith(".js")) return "application/javascript";
        if (lower.endsWith(".png")) return "image/png";
        if (lower.endsWith(".jpg") || lower.endsWith(".jpeg")) return "image/jpeg";
        if (lower.endsWith(".svg")) return "image/svg+xml";
        if (lower.endsWith(".json")) return "application/json";
        if (lower.endsWith(".woff2")) return "font/woff2";
        return "text/html";
    }

    private boolean hasLocationPermission() {
        return checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
                || checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED;
    }

    @Override
    public void onRequestPermissionsResult(int requestCode, String[] permissions, int[] grantResults) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults);
        if (requestCode != REQ_LOCATION) return;
        boolean granted = hasLocationPermission();
        if (pendingGeoCallback != null) {
            pendingGeoCallback.invoke(pendingGeoOrigin, granted, false);
            pendingGeoCallback = null;
            pendingGeoOrigin = null;
        }
        if (pendingLocateAfterPermission) {
            pendingLocateAfterPermission = false;
            if (granted) {
                performNativeLocate();
            } else {
                dispatchLocation(null);
            }
        }
    }

    @SuppressWarnings("deprecation")
    private void applySystemBars(boolean light) {
        Window window = getWindow();
        int bg = light ? Color.WHITE : Color.BLACK;
        window.setStatusBarColor(bg);
        window.setNavigationBarColor(bg);
        View decor = window.getDecorView();
        int flags = decor.getSystemUiVisibility();
        if (light) {
            flags |= View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR;
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                flags |= View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR;
            }
        } else {
            flags &= ~View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR;
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                flags &= ~View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR;
            }
        }
        decor.setSystemUiVisibility(flags);
        if (root != null) root.setBackgroundColor(bg);
        if (webView != null) webView.setBackgroundColor(bg);
    }

    private void openExternal(Uri uri) {
        try {
            Intent intent = new Intent(Intent.ACTION_VIEW, uri);
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            startActivity(intent);
        } catch (ActivityNotFoundException e) {
            Toast.makeText(this, "未找到可打开该链接的应用", Toast.LENGTH_SHORT).show();
        } catch (Throwable t) {
            Toast.makeText(this, "打开链接失败", Toast.LENGTH_SHORT).show();
        }
    }

    // ===== 原生定位（不依赖 Google 服务，供 JS 的 AndroidBridge.locate() 调用） =====

    private void beginNativeLocate() {
        if (destroyed) return;
        if (!hasLocationPermission()) {
            pendingLocateAfterPermission = true;
            requestPermissions(new String[]{
                    Manifest.permission.ACCESS_FINE_LOCATION,
                    Manifest.permission.ACCESS_COARSE_LOCATION
            }, REQ_LOCATION);
            return;
        }
        performNativeLocate();
    }

    private void performNativeLocate() {
        Location best = null;
        try {
            final LocationManager lm = (LocationManager) getSystemService(LOCATION_SERVICE);
            if (lm == null) {
                dispatchLocation(null);
                return;
            }
            for (String provider : lm.getProviders(true)) {
                Location l;
                try {
                    l = lm.getLastKnownLocation(provider);
                } catch (SecurityException se) {
                    continue;
                }
                if (l != null && (best == null || l.getTime() > best.getTime())) {
                    best = l;
                }
            }
            if (best != null && System.currentTimeMillis() - best.getTime() < 10 * 60 * 1000L) {
                dispatchLocation(best);
                return;
            }
            final LocationListener listener = new LocationListener() {
                @Override
                public void onLocationChanged(Location location) {
                    try {
                        lm.removeUpdates(this);
                    } catch (Exception ignore) {
                    }
                    dispatchLocation(location);
                }

                @Override
                public void onStatusChanged(String provider, int status, Bundle extras) {
                }

                @Override
                public void onProviderEnabled(String provider) {
                }

                @Override
                public void onProviderDisabled(String provider) {
                }
            };
            boolean requested = false;
            for (String provider : lm.getProviders(true)) {
                try {
                    lm.requestSingleUpdate(provider, listener, Looper.getMainLooper());
                    requested = true;
                } catch (Exception ignore) {
                }
            }
            if (!requested) {
                dispatchLocation(best);
                return;
            }
            final Location fallback = best;
            locateTimeout = new Runnable() {
                @Override
                public void run() {
                    locateTimeout = null;
                    try {
                        lm.removeUpdates(listener);
                    } catch (Exception ignore) {
                    }
                    dispatchLocation(fallback);
                }
            };
            handler.postDelayed(locateTimeout, 8000);
        } catch (SecurityException e) {
            dispatchLocation(null);
        } catch (Throwable t) {
            Log.e(TAG, "native locate failed", t);
            dispatchLocation(best);
        }
    }

    private void dispatchLocation(Location loc) {
        if (locateTimeout != null) {
            handler.removeCallbacks(locateTimeout);
            locateTimeout = null;
        }
        WebView wv = webView;
        if (wv == null) return;
        String js;
        if (loc != null) {
            js = "window.onAndroidLocation&&window.onAndroidLocation("
                    + String.format(Locale.US, "%.6f", loc.getLatitude()) + ","
                    + String.format(Locale.US, "%.6f", loc.getLongitude()) + ")";
        } else {
            js = "window.onAndroidLocation&&window.onAndroidLocation(null,null)";
        }
        try {
            wv.evaluateJavascript(js, null);
        } catch (Throwable ignore) {
        }
    }

    /** 供页面 JS 调用的原生桥 */
    public class Bridge {
        @JavascriptInterface
        public void setTheme(final boolean light) {
            runOnUiThread(new Runnable() {
                @Override
                public void run() {
                    applySystemBars(light);
                }
            });
        }

        @JavascriptInterface
        public void openUrl(final String url) {
            runOnUiThread(new Runnable() {
                @Override
                public void run() {
                    if (url != null && url.length() > 0) {
                        openExternal(Uri.parse(url));
                    }
                }
            });
        }

        @JavascriptInterface
        public void showToast(final String message) {
            runOnUiThread(new Runnable() {
                @Override
                public void run() {
                    if (message != null) {
                        Toast.makeText(MainActivity.this, message, Toast.LENGTH_SHORT).show();
                    }
                }
            });
        }

        @JavascriptInterface
        public void locate() {
            runOnUiThread(new Runnable() {
                @Override
                public void run() {
                    beginNativeLocate();
                }
            });
        }

        @JavascriptInterface
        public void exitApp() {
            runOnUiThread(new Runnable() {
                @Override
                public void run() {
                    finish();
                }
            });
        }
    }

    @Override
    public void onBackPressed() {
        final WebView wv = webView;
        if (wv == null || !pageVisible) {
            super.onBackPressed();
            return;
        }
        wv.evaluateJavascript(
                "(function(){try{return window.androidBack?!!window.androidBack():false}catch(e){return false}})()",
                new ValueCallback<String>() {
                    @Override
                    public void onReceiveValue(String value) {
                        // 页面未处理（已在首页且无弹层）时退出应用
                        if (!"true".equals(value)) {
                            finish();
                        }
                    }
                });
    }

    @Override
    protected void onResume() {
        super.onResume();
        if (webView != null) {
            try {
                webView.onResume();
            } catch (Throwable ignore) {
            }
        }
    }

    @Override
    protected void onPause() {
        if (webView != null) {
            try {
                webView.onPause();
            } catch (Throwable ignore) {
            }
        }
        super.onPause();
    }

    private void detachWebView(WebView wv) {
        webView = null;
        if (wv == null) return;
        try {
            wv.stopLoading();
        } catch (Throwable ignore) {
        }
        try {
            wv.removeJavascriptInterface("AndroidBridge");
        } catch (Throwable ignore) {
        }
        try {
            if (wv.getParent() instanceof ViewGroup) {
                ((ViewGroup) wv.getParent()).removeView(wv);
            }
        } catch (Throwable ignore) {
        }
        try {
            wv.destroy();
        } catch (Throwable ignore) {
        }
    }

    @Override
    protected void onDestroy() {
        destroyed = true;
        handler.removeCallbacksAndMessages(null);
        if (locateTimeout != null) {
            handler.removeCallbacks(locateTimeout);
            locateTimeout = null;
        }
        detachWebView(webView);
        super.onDestroy();
    }
}
