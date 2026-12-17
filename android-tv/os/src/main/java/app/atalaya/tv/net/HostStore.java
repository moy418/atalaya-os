package app.atalaya.tv.net;

import app.atalaya.tv.L;
import android.content.Context;
import android.content.SharedPreferences;
import android.os.Build;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;

import org.bouncycastle.util.encoders.Base64;
import org.json.JSONArray;
import org.json.JSONObject;

import java.security.KeyStore;
import java.security.SecureRandom;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Locale;

import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

import app.atalaya.tv.proto.Crypto;
import app.atalaya.tv.proto.Proto;

/**
 * Saved computers, pinned host keys (trust on first pairing), the TV's long-term identity and settings.
 * Everything lives in the app's private storage; the identity seed is additionally wrapped with an
 * Android Keystore key when the TV supports it.
 */
public final class HostStore implements HostConnection.PinStore {
    private static final String TAG = "AtalayaStore";
    private static final String KEY_ALIAS = "atalaya-identity-wrap";

    public static final int WORKSPACE_PORT = 47701;
    public static final String FIXED_LINUX_ID = "fixed-linux";
    public static final String FIXED_WINDOWS_ID = "fixed-windows";
    public static final String FIXED_MAC_ID = "fixed-mac";

    public enum SystemKind { MAC, LINUX, WINDOWS, UNKNOWN }

    public static final class FixedComputer {
        public final String id;
        public final String name;
        public final SystemKind system;
        public final String address;
        public final int mirrorPort;
        public final int workspacePort;
        public final String offlineMessage;

        FixedComputer(String id, String name, SystemKind system, String address,
                      int mirrorPort, int workspacePort, String offlineMessage) {
            this.id = id;
            this.name = name;
            this.system = system;
            this.address = address;
            this.mirrorPort = mirrorPort;
            this.workspacePort = workspacePort;
            this.offlineMessage = offlineMessage;
        }

        public boolean hasWorkspace() { return workspacePort > 0; }

        public boolean matchesPort(int port) {
            return port == mirrorPort || (workspacePort > 0 && port == workspacePort);
        }
    }

    /** No built-in computers: everything is found with Bonjour or added by address. */
    private static final List<FixedComputer> FIXED_COMPUTERS = Collections.emptyList();

    public static List<FixedComputer> fixedComputers() { return FIXED_COMPUTERS; }

    public static SystemKind inferSystem(String name) {
        if (name == null) return SystemKind.UNKNOWN;
        String n = name.toLowerCase(Locale.ROOT);
        if (n.contains("mac") || n.contains("imac") || n.contains("macbook") || n.contains("mbp")
                || n.contains("mba") || n.contains("darwin") || n.contains("apple")) {
            return SystemKind.MAC;
        }
        if (n.contains("win") || n.contains("windows")) {
            return SystemKind.WINDOWS;
        }
        if (n.contains("linux") || n.contains("ubuntu") || n.contains("arch") || n.contains("omarchy")
                || n.contains("fedora") || n.contains("debian") || n.contains("hypr") || n.contains("mock")) {
            return SystemKind.LINUX;
        }
        return SystemKind.UNKNOWN;
    }

    public static final class Host {
        public String id;          // stable local id
        public String fixedId;     // fixed computer id (unused in the public build)
        public String name;        // what the computer calls itself
        public String address;     // IP or host name
        public int port = Proto.DEFAULT_PORT;
        public String hostID;      // Atalaya host id, once connected
        public boolean paired;
        public long lastUsed;
        public transient boolean online;   // seen on the network right now

        JSONObject toJson() throws org.json.JSONException {
            return new JSONObject().put("id", id).put("fixedId", fixedId == null ? "" : fixedId)
                    .put("name", name).put("address", address).put("port", port)
                    .put("hostID", hostID == null ? "" : hostID).put("paired", paired).put("lastUsed", lastUsed);
        }

        static Host fromJson(JSONObject o) {
            Host h = new Host();
            h.id = o.optString("id");
            h.fixedId = o.optString("fixedId", "");
            if (h.fixedId.isEmpty()) h.fixedId = null;
            h.name = o.optString("name");
            h.address = o.optString("address");
            h.port = o.optInt("port", Proto.DEFAULT_PORT);
            h.hostID = o.optString("hostID", "");
            if (h.hostID.isEmpty()) h.hostID = null;
            h.paired = o.optBoolean("paired");
            h.lastUsed = o.optLong("lastUsed");
            return h;
        }

        public String label() { return address + (port == Proto.DEFAULT_PORT ? "" : ":" + port); }
    }

    private static HostStore instance;
    private final SharedPreferences prefs;
    private Crypto.Identity identity;

    public static synchronized HostStore get(Context c) {
        if (instance == null) instance = new HostStore(c.getApplicationContext());
        return instance;
    }

    private HostStore(Context c) {
        prefs = c.getSharedPreferences("atalaya", Context.MODE_PRIVATE);
    }

    // MARK: Hosts

    public synchronized List<Host> hosts() {
        List<Host> list = new ArrayList<>();
        try {
            JSONArray a = new JSONArray(prefs.getString("hosts", "[]"));
            for (int i = 0; i < a.length(); i++) list.add(Host.fromJson(a.getJSONObject(i)));
        } catch (org.json.JSONException e) {
            L.w(TAG, "bad hosts json", e);
        }
        Collections.sort(list, (x, y) -> Long.compare(y.lastUsed, x.lastUsed));
        return list;
    }

    private void save(List<Host> list) {
        JSONArray a = new JSONArray();
        try {
            for (Host h : list) a.put(h.toJson());
        } catch (org.json.JSONException ignored) {
        }
        prefs.edit().putString("hosts", a.toString()).apply();
    }

    public synchronized Host find(String id) {
        for (Host h : hosts()) if (h.id.equals(id)) return h;
        return null;
    }

    public synchronized Host findByAddress(String address, int port) {
        for (Host h : hosts()) if (h.address.equalsIgnoreCase(address) && h.port == port) return h;
        return null;
    }

    /** Finds a saved entry corresponding to one of the fixed computers and specific port. */
    public synchronized Host findForFixed(FixedComputer fc, String effectiveAddress, int port) {
        List<Host> list = hosts();
        for (Host h : list) {
            if (fc.id.equals(h.fixedId) && h.port == port) return h;
        }
        String addr = effectiveAddress == null || effectiveAddress.isEmpty() ? fc.address : effectiveAddress;
        for (Host h : list) {
            if (h.fixedId == null && h.address.equalsIgnoreCase(addr) && h.port == port) {
                SystemKind inferred = inferSystem(h.name);
                if (fc.system == SystemKind.WINDOWS && inferred != SystemKind.WINDOWS) continue;
                if (fc.system == SystemKind.LINUX && inferred == SystemKind.WINDOWS) continue;
                return h;
            }
        }
        return null;
    }

    public synchronized boolean isFixedPaired(FixedComputer fc, String effectiveAddress) {
        Host mirror = findForFixed(fc, effectiveAddress, fc.mirrorPort);
        if (mirror != null && mirror.paired) return true;
        if (fc.hasWorkspace()) {
            Host ws = findForFixed(fc, effectiveAddress, fc.workspacePort);
            if (ws != null && ws.paired) return true;
        }
        return false;
    }

    public synchronized Host upsertForFixed(FixedComputer fc, String effectiveAddress, int port, String displayName) {
        String addr = effectiveAddress == null || effectiveAddress.isEmpty() ? fc.address : effectiveAddress;
        Host existing = findForFixed(fc, addr, port);
        List<Host> list = hosts();
        if (existing != null) {
            for (Host h : list) {
                if (h.id.equals(existing.id)) {
                    h.fixedId = fc.id;
                    h.address = addr;
                    if (displayName != null && !displayName.isEmpty()) h.name = displayName;
                    save(list);
                    return h;
                }
            }
        }
        Host h = new Host();
        h.id = Long.toHexString(new SecureRandom().nextLong());
        h.fixedId = fc.id;
        h.name = displayName == null || displayName.isEmpty() ? fc.name : displayName;
        h.address = addr;
        h.port = port;
        list.add(h);
        save(list);
        return h;
    }

    public synchronized void unpairFixed(FixedComputer fc, String effectiveAddress) {
        Host mirror = findForFixed(fc, effectiveAddress, fc.mirrorPort);
        if (mirror != null) remove(mirror.id);
        if (fc.hasWorkspace()) {
            Host ws = findForFixed(fc, effectiveAddress, fc.workspacePort);
            if (ws != null) remove(ws.id);
        }
    }

    /** Adds or updates (by address). Returns the stored entry. */
    public synchronized Host upsert(String name, String address, int port) {
        List<Host> list = hosts();
        for (Host h : list) {
            if (h.address.equalsIgnoreCase(address) && h.port == port) {
                if (name != null && !name.isEmpty()) h.name = name;
                save(list);
                return h;
            }
        }
        Host h = new Host();
        h.id = Long.toHexString(new SecureRandom().nextLong());
        h.name = name == null || name.isEmpty() ? address : name;
        h.address = address;
        h.port = port;
        list.add(h);
        save(list);
        return h;
    }

    public synchronized void update(Host updated) {
        List<Host> list = hosts();
        for (int i = 0; i < list.size(); i++) {
            if (list.get(i).id.equals(updated.id)) list.set(i, updated);
        }
        save(list);
    }

    public synchronized void remove(String id) {
        List<Host> list = hosts();
        Host gone = null;
        for (Host h : list) if (h.id.equals(id)) gone = h;
        if (gone == null) return;
        list.remove(gone);
        save(list);
        if (gone.hostID != null) {
            boolean stillUsed = false;
            for (Host h : list) if (gone.hostID.equals(h.hostID)) stillUsed = true;
            if (!stillUsed) prefs.edit().remove("hostKey." + gone.hostID).apply();
        }
        prefs.edit().remove("scale." + id).apply();
    }

    // MARK: Pins

    @Override
    public byte[] pinnedKey(String hostID) {
        String s = prefs.getString("hostKey." + hostID, null);
        return s == null ? null : Base64.decode(s);
    }

    @Override
    public void pin(String hostID, String hostName, byte[] key) {
        prefs.edit().putString("hostKey." + hostID, Base64.toBase64String(key)).apply();
    }

    // MARK: Identity

    public synchronized Crypto.Identity identity() {
        if (identity != null) return identity;
        byte[] seed = null;
        String wrapped = prefs.getString("identity.wrapped", null);
        String plain = prefs.getString("identity.plain", null);
        if (wrapped != null) seed = unwrap(wrapped);
        if (seed == null && plain != null) seed = Base64.decode(plain);
        if (seed == null) {
            if (wrapped != null) L.w(TAG, "could not unwrap the identity; creating a new one (pair again)");
            seed = Crypto.Identity.newSeed();
            String w = wrap(seed);
            SharedPreferences.Editor e = prefs.edit();
            if (w != null) e.putString("identity.wrapped", w).remove("identity.plain");
            else e.putString("identity.plain", Base64.toBase64String(seed)).remove("identity.wrapped");
            e.commit();
        }
        identity = new Crypto.Identity(seed);
        return identity;
    }

    private static SecretKey wrapKey(boolean create) throws Exception {
        KeyStore ks = KeyStore.getInstance("AndroidKeyStore");
        ks.load(null);
        if (ks.containsAlias(KEY_ALIAS)) return ((KeyStore.SecretKeyEntry) ks.getEntry(KEY_ALIAS, null)).getSecretKey();
        if (!create) return null;
        KeyGenerator g = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore");
        g.init(new KeyGenParameterSpec.Builder(KEY_ALIAS, KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build());
        return g.generateKey();
    }

    private static String wrap(byte[] seed) {
        try {
            SecretKey k = wrapKey(true);
            Cipher c = Cipher.getInstance("AES/GCM/NoPadding");
            c.init(Cipher.ENCRYPT_MODE, k);
            byte[] iv = c.getIV();
            byte[] ct = c.doFinal(seed);
            byte[] out = new byte[1 + iv.length + ct.length];
            out[0] = (byte) iv.length;
            System.arraycopy(iv, 0, out, 1, iv.length);
            System.arraycopy(ct, 0, out, 1 + iv.length, ct.length);
            return Base64.toBase64String(out);
        } catch (Throwable t) {
            L.w(TAG, "keystore wrap unavailable: " + t);
            return null;
        }
    }

    private static byte[] unwrap(String s) {
        try {
            byte[] in = Base64.decode(s);
            int ivLen = in[0];
            SecretKey k = wrapKey(false);
            if (k == null) return null;
            Cipher c = Cipher.getInstance("AES/GCM/NoPadding");
            c.init(Cipher.DECRYPT_MODE, k, new GCMParameterSpec(128, in, 1, ivLen));
            return c.doFinal(in, 1 + ivLen, in.length - 1 - ivLen);
        } catch (Throwable t) {
            L.w(TAG, "keystore unwrap failed: " + t);
            return null;
        }
    }

    // MARK: Settings

    /** "4k" (sharp, 30 fps on this kind of TV chip) or "1080" (60 fps). */
    public String quality() {
        // Una sola vez (2026-12-02): se borra un "1080" que se quedó guardado por un cambio anterior; en "auto" una tele 4K pide 4K.
        if (!prefs.getBoolean("quality_reset_20261202", false)) {
            prefs.edit().putString("quality", "auto").putBoolean("quality_reset_20261202", true).apply();
        }
        return prefs.getString("quality", "auto");
    }
    public void setQuality(String q) { prefs.edit().putString("quality", q).apply(); }

    /** Desktop width in points the computer should use: 1280 (large), 1600 (medium), 1920 (small). */
    public int textSize() { return prefs.getInt("textSize", 1280); }
    public void setTextSize(int points) { prefs.edit().putInt("textSize", points).apply(); }

    public boolean showStats() { return prefs.getBoolean("stats", false); }
    public void setShowStats(boolean b) { prefs.edit().putBoolean("stats", b).apply(); }

    public boolean soundEnabled() { return prefs.getBoolean("sound", true); }
    public void setSoundEnabled(boolean b) { prefs.edit().putBoolean("sound", b).apply(); }

    /** Per-computer workspace display scale in percent (0 = unset; valid presets: 100, 125, 150, 175, 200). */
    public int workspaceScalePercent(String hostLocalId) {
        if (hostLocalId == null || hostLocalId.isEmpty()) return 0;
        return prefs.getInt("scale." + hostLocalId, 0);
    }

    public void setWorkspaceScalePercent(String hostLocalId, int percent) {
        if (hostLocalId == null || hostLocalId.isEmpty()) return;
        prefs.edit().putInt("scale." + hostLocalId, percent).apply();
    }

    /** Stable per-install code for the (disabled) phone companion. */
    public synchronized String companionCode() {
        String c = prefs.getString("companionCode", null);
        if (c == null) {
            c = String.format(Locale.US, "%06d", new SecureRandom().nextInt(1000000));
            prefs.edit().putString("companionCode", c).apply();
        }
        return c;
    }

    public static String deviceName() {
        String m = Build.MANUFACTURER == null ? "" : Build.MANUFACTURER.trim();
        if (m.isEmpty() || m.equalsIgnoreCase("unknown")) m = "Tele";
        m = m.substring(0, 1).toUpperCase(Locale.ROOT) + m.substring(1);
        return m + " (Atalaya TV)";
    }
}
