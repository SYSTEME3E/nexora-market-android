#!/usr/bin/env bash
# native-tweaks.sh - execute apres "cap add/sync android", avant la compilation.
set -euo pipefail
APPDIR="$(cd "$(dirname "$0")/.." && pwd)"
AND="$APPDIR/android"
[ -d "$AND/app" ] || { echo "ERREUR : projet Android introuvable ($AND). Ce script doit tourner apres cap add/sync android."; exit 1; }
CODE="${MARKET_VERSION_CODE:-1}"
NAME="${MARKET_VERSION_NAME:-1.0.$CODE}"

# 1) Version de l'application (affichee dans le splash, comparee par la mise a jour automatique)
GRADLE="$AND/app/build.gradle"
sed -i -E "s/versionCode( =)? [0-9]+/versionCode $CODE/; s/versionName( =)? \"[^\"]*\"/versionName \"$NAME\"/" "$GRADLE"
grep -q "versionCode $CODE" "$GRADLE" || { echo "ERREUR : versionCode non modifie dans $GRADLE"; exit 1; }
grep -q "versionName \"$NAME\"" "$GRADLE" || { echo "ERREUR : versionName non modifie dans $GRADLE"; exit 1; }
echo "Version : $NAME (code $CODE)"

# 3) Splash natif : logo Nexora Market sur fond bleu (puis le site affiche le meme ecran)
RES0="$AND/app/src/main/res"
mkdir -p "$RES0/drawable-nodpi" "$RES0/drawable"
if [ -f "$APPDIR/assets/splash-logo.png" ]; then
  cp "$APPDIR/assets/splash-logo.png" "$RES0/drawable-nodpi/splash_logo.png"
  SPLASH_ICON="@drawable/splash_logo"
else
  echo "ERREUR : assets/splash-logo.png introuvable"; exit 1
fi
python3 - "$AND" "$SPLASH_ICON" <<'PY'
import os, re, sys
res = os.path.join(sys.argv[1], "app", "src", "main", "res")
icon = sys.argv[2]
styles = os.path.join(res, "values", "styles.xml")
s = open(styles, encoding="utf-8").read()
m = re.search(r'(<style\s+name="AppTheme\.NoActionBarLaunch"[^>]*>)(.*?)(</style>)', s, re.S)
if not m:
    print("ERREUR : theme AppTheme.NoActionBarLaunch introuvable dans styles.xml"); print(s); sys.exit(1)
body = re.sub(r'\s*<item name="windowSplashScreen[A-Za-z]*">[^<]*</item>', '', m.group(2))
add = ('\n        <item name="windowSplashScreenBackground">#074CE7</item>'
       '\n        <item name="windowSplashScreenAnimatedIcon">%s</item>\n    ') % icon
s = s[:m.start(2)] + body.rstrip() + add + s[m.end(2):]
open(styles, "w", encoding="utf-8").write(s)
print("Splash natif : fond bleu + logo", icon)
PY

# 3b) Splash "classique" : supprime l'image drawable/splash.png (petit logo flou) et la remplace par un fond blanc pur.
#     Ce bloc doit s'executer APRES prepare-assets.sh, sinon l'image est regeneree.
find "$RES0" -type f \( -name "splash.png" -o -name "splash.jpg" -o -name "splash.webp" \) -print -delete || true
mkdir -p "$RES0/drawable"
cat > "$RES0/drawable/splash.xml" <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<shape xmlns:android="http://schemas.android.com/apk/res/android" android:shape="rectangle">
    <solid android:color="#074CE7" />
</shape>
XML
if find "$RES0" -type f -name "splash.png" | grep -q .; then echo "ERREUR : splash.png encore present"; exit 1; fi
echo "Splash classique : fond bleu uni, sans image"

# 3c) Mise a jour integree : autorise l'appli a proposer l'installation de son nouvel APK.
MANIFEST="$AND/app/src/main/AndroidManifest.xml"
grep -q REQUEST_INSTALL_PACKAGES "$MANIFEST" || sed -i 's#</manifest>#    <uses-permission android:name="android.permission.REQUEST_INSTALL_PACKAGES" />\n</manifest>#' "$MANIFEST"
grep -q REQUEST_INSTALL_PACKAGES "$MANIFEST" || { echo "ERREUR : permission d'installation non ajoutee"; exit 1; }

# 3d) Appels vocaux et video (WebRTC) : micro, camera et notifications.
#     Sans ces lignes, Android refuse le micro ("Aucune autorisation demandee").
for P in RECORD_AUDIO CAMERA MODIFY_AUDIO_SETTINGS POST_NOTIFICATIONS; do
  grep -q "android.permission.$P\"" "$MANIFEST" || sed -i "s#</manifest>#    <uses-permission android:name=\"android.permission.$P\" />\n</manifest>#" "$MANIFEST"
  grep -q "android.permission.$P\"" "$MANIFEST" || { echo "ERREUR : permission $P non ajoutee"; exit 1; }
done
grep -q "android.hardware.camera" "$MANIFEST" || sed -i 's#</manifest>#    <uses-feature android:name="android.hardware.camera" android:required="false" />\n</manifest>#' "$MANIFEST"
grep -q "android.hardware.camera" "$MANIFEST" || { echo "ERREUR : uses-feature camera non ajoutee"; exit 1; }
echo "Permissions appels : micro, camera, notifications"

# 3e) Notifications push : le plugin Capacitor et le fichier Firebase doivent etre presents.
grep -q "capacitor-push-notifications" "$AND/capacitor.settings.gradle" \
  || { echo "ERREUR : plugin push-notifications absent du projet Android (package.json, puis npm install et cap sync)"; exit 1; }
[ -s "$AND/app/google-services.json" ] || { echo "ERREUR : android/app/google-services.json manquant"; exit 1; }
grep -q "com.google.gms.google-services" "$AND/app/build.gradle" "$AND/build.gradle" \
  || { echo "ERREUR : plugin Gradle google-services non branche par Capacitor"; exit 1; }
echo "Notifications push : plugin et fichier Firebase presents"

# 4) Ecran de lancement natif : meme visuel que le splash (logo + spinner sur fond bleu).
#    Il reste affiche tant que l'accueil du site n'est pas pret, puis disparait en fondu :
#    plus de page blanche, de page "Verification de la connexion" ni de spinner intermediaire.
#    Barres systeme : bleues pendant le lancement, puis claires (fond clair + icones sombres).
MAIN=$(find "$AND/app/src/main/java" -name MainActivity.java 2>/dev/null | head -1)
if [ -n "$MAIN" ]; then
  PKG=$(grep -m1 -E "^package " "$MAIN" | sed -E "s/^package ([^;]+);.*/\1/")
  cat > "$MAIN" <<'JAVA'
package __PKG__;

import android.content.ContentValues;
import android.content.Intent;
import android.content.res.ColorStateList;
import android.graphics.Color;
import android.graphics.drawable.ColorDrawable;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Environment;
import android.os.Handler;
import android.os.Looper;
import android.provider.MediaStore;
import android.util.Base64;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.webkit.WebView;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.ProgressBar;
import android.widget.Toast;
import androidx.activity.EdgeToEdge;
import androidx.activity.OnBackPressedCallback;
import androidx.core.content.ContextCompat;
import androidx.core.view.WindowCompat;
import androidx.core.view.WindowInsetsControllerCompat;
import com.getcapacitor.BridgeActivity;
import java.io.File;
import java.io.FileOutputStream;
import java.io.OutputStream;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

public class MainActivity extends BridgeActivity {
    private static final int BLUE = 0xFF074CE7;
    private static final long POLL_MS = 150;
    private static final long MAX_WAIT_MS = 10000;
    // Accueil pret = ses titres sont affiches (ou la page d'erreur hors-ligne).
    private static final String READY_JS =
        "(function(){try{var t=document.body?document.body.innerText:'';"
        + "return t.indexOf('Offres du moment')>-1||t.indexOf('Recommand\u00e9s pour vous')>-1"
        + "||t.indexOf('Impossible de charger')>-1;}catch(e){return false;}})()";

    private final Handler handler = new Handler(Looper.getMainLooper());
    private FrameLayout overlay;
    private long startedAt;
    private int dlTries = 0;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        EdgeToEdge.enable(this);
        showOverlay();
        handler.postDelayed(this::installDownloads, 300);
        // Touche retour du telephone : declaree ici, elle passe avant celle de Capacitor.
        getOnBackPressedDispatcher().addCallback(this, new OnBackPressedCallback(true) {
            @Override
            public void handleOnBackPressed() {
                retourTelephone();
            }
        });
    }

    // Retour : page precedente ; sans historique, accueil du Market ; a l'accueil, on quitte l'application.
    private void retourTelephone() {
        if (overlay != null) return; // ecran de lancement : on ignore
        final WebView wv = getBridge() != null ? getBridge().getWebView() : null;
        if (wv == null) { finish(); return; }
        if (wv.canGoBack()) { wv.goBack(); return; }
        wv.evaluateJavascript(
            "(function(){try{return (location.pathname==='/'||location.pathname==='')&&!location.search;}catch(e){return true;}})()",
            v -> {
                if ("true".equals(v)) finish();
                else wv.evaluateJavascript("location.replace('/')", null);
            });
    }

    @Override
    public void onDestroy() {
        handler.removeCallbacksAndMessages(null);
        super.onDestroy();
    }

    // Telechargements (ex. recu PDF) : le WebView ne sait pas les gerer seul.
    private void installDownloads() {
        WebView wv = getBridge() != null ? getBridge().getWebView() : null;
        if (wv == null) {
            if (++dlTries < 40) handler.postDelayed(this::installDownloads, 250);
            return;
        }
        wv.setDownloadListener((url, userAgent, contentDisposition, mimeType, contentLength) ->
            handleDownload(url, contentDisposition, mimeType));
    }

    private void handleDownload(String url, String cd, String mime) {
        try {
            if (url == null) return;
            if (!url.startsWith("data:")) {
                startActivity(new Intent(Intent.ACTION_VIEW, Uri.parse(url)));
                return;
            }
            int comma = url.indexOf(',');
            if (comma < 0) return;
            String head = url.substring(5, comma);
            if (!head.contains(";base64")) return;
            byte[] data = Base64.decode(url.substring(comma + 1), Base64.DEFAULT);
            String type = (mime != null && !mime.isEmpty()) ? mime : "application/pdf";
            String name = "recu-nexora.pdf";
            if (cd != null) {
                Matcher m = Pattern.compile("filename\\*?=(?:UTF-8'')?\"?([^\";]+)\"?").matcher(cd);
                if (m.find()) name = m.group(1).trim();
            }
            if (Build.VERSION.SDK_INT >= 29) {
                ContentValues v = new ContentValues();
                v.put(MediaStore.MediaColumns.DISPLAY_NAME, name);
                v.put(MediaStore.MediaColumns.MIME_TYPE, type);
                v.put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS);
                Uri uri = getContentResolver().insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, v);
                if (uri == null) throw new Exception("insert");
                OutputStream os = getContentResolver().openOutputStream(uri);
                os.write(data);
                os.close();
                Toast.makeText(this, "Re\u00e7u enregistr\u00e9 dans T\u00e9l\u00e9chargements", Toast.LENGTH_LONG).show();
                try {
                    Intent i = new Intent(Intent.ACTION_VIEW);
                    i.setDataAndType(uri, type);
                    i.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_ACTIVITY_NEW_TASK);
                    startActivity(i);
                } catch (Exception ignored) { }
            } else {
                File dir = getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS);
                File f = new File(dir, name);
                FileOutputStream os = new FileOutputStream(f);
                os.write(data);
                os.close();
                Toast.makeText(this, "Re\u00e7u enregistr\u00e9 : " + f.getAbsolutePath(), Toast.LENGTH_LONG).show();
            }
        } catch (Exception e) {
            Toast.makeText(this, "Impossible d'enregistrer le fichier", Toast.LENGTH_LONG).show();
        }
    }

    private void setBarIcons(boolean dark) {
        WindowInsetsControllerCompat c = WindowCompat.getInsetsController(getWindow(), getWindow().getDecorView());
        c.setAppearanceLightStatusBars(dark);
        c.setAppearanceLightNavigationBars(dark);
    }

    private void showOverlay() {
        getWindow().setBackgroundDrawable(new ColorDrawable(BLUE));
        setBarIcons(false);
        float d = getResources().getDisplayMetrics().density;

        overlay = new FrameLayout(this);
        overlay.setBackgroundColor(BLUE);
        overlay.setClickable(true);

        ImageView logo = new ImageView(this);
        logo.setImageResource(R.drawable.splash_logo);
        logo.setScaleType(ImageView.ScaleType.FIT_CENTER);
        int size = (int) (288 * d);
        overlay.addView(logo, new FrameLayout.LayoutParams(size, size, Gravity.CENTER));

        ProgressBar spinner = new ProgressBar(this);
        spinner.setIndeterminate(true);
        spinner.setIndeterminateTintList(ColorStateList.valueOf(Color.WHITE));
        int ps = (int) (32 * d);
        FrameLayout.LayoutParams lp = new FrameLayout.LayoutParams(ps, ps, Gravity.CENTER);
        lp.topMargin = (int) (200 * d);
        overlay.addView(spinner, lp);

        addContentView(overlay, new ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
        startedAt = System.currentTimeMillis();
        handler.postDelayed(this::checkReady, POLL_MS);
    }

    private void checkReady() {
        if (overlay == null) return;
        if (System.currentTimeMillis() - startedAt > MAX_WAIT_MS) {
            hideOverlay();
            return;
        }
        WebView wv = getBridge() != null ? getBridge().getWebView() : null;
        if (wv == null) {
            handler.postDelayed(this::checkReady, POLL_MS);
            return;
        }
        wv.evaluateJavascript(READY_JS, v -> {
            if ("true".equals(v)) hideOverlay();
            else handler.postDelayed(this::checkReady, POLL_MS);
        });
    }

    private void hideOverlay() {
        if (overlay == null) return;
        final View o = overlay;
        overlay = null;
        getWindow().setBackgroundDrawable(ContextCompat.getDrawable(this, R.drawable.nx_window_bg));
        setBarIcons(true);
        o.animate().alpha(0f).setDuration(180).withEndAction(() -> {
            ViewGroup parent = (ViewGroup) o.getParent();
            if (parent != null) parent.removeView(o);
        }).start();
    }
}
JAVA
  sed -i "s/__PKG__/$PKG/" "$MAIN"
  grep -q "retourTelephone" "$MAIN" || { echo "ERREUR : gestion du retour absente de MainActivity"; exit 1; }
  echo "MainActivity : ecran de lancement natif ($PKG)"
else
  echo "Avertissement : MainActivity.java introuvable"
fi
