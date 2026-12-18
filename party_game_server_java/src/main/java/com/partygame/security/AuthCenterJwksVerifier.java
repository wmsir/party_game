package com.partygame.security;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Component;
import org.springframework.util.StringUtils;

import java.math.BigInteger;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.charset.StandardCharsets;
import java.security.KeyFactory;
import java.security.Signature;
import java.security.interfaces.RSAPublicKey;
import java.security.spec.RSAPublicKeySpec;
import java.time.Duration;
import java.time.Instant;
import java.util.Arrays;
import java.util.Base64;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.atomic.AtomicLong;
import java.util.stream.Collectors;

/**
 * FWPT 统一认证中心 (OneID 2.0) RS256 JWKS 本地零 RPC 验签器。
 * 使用 JDK 标准 RSA SHA-256 验签与内存公钥缓存（默认 5 分钟 TTL + 未知 kid 冷却刷新），
 * 强制校验 alg=RS256、kid、签名、exp!=null、nbf、iss、aud 与 sub，并解析 legacy_oneid_id。
 */
@Slf4j
@Component
public class AuthCenterJwksVerifier {

    private static final long JWKS_CACHE_TTL_MS = 300_000L;
    private static final long UNKNOWN_KID_COOLDOWN_MS = 15_000L;
    private static final long ALLOWED_CLOCK_SKEW_SECONDS = 10L;

    @Value("${party.auth-center.enabled:true}")
    private boolean enabled = true;

    @Value("${party.auth-center.jwks-url:https://fwpt.cn/auth/.well-known/jwks.json,https://auth.fwpt.cn/.well-known/jwks.json}")
    private String jwksUrl = "https://fwpt.cn/auth/.well-known/jwks.json,https://auth.fwpt.cn/.well-known/jwks.json";

    @Value("${party.auth-center.issuer:https://fwpt.cn/auth,https://auth.fwpt.cn}")
    private String expectedIssuer = "https://fwpt.cn/auth,https://auth.fwpt.cn";

    @Value("${party.auth-center.allowed-audiences:party-game,party_game,party,fwpt-all}")
    private String allowedAudiencesRaw = "party-game,party_game,party,fwpt-all";

    private final HttpClient httpClient;
    private final ObjectMapper objectMapper;

    private volatile Map<String, RSAPublicKey> keyMap = new ConcurrentHashMap<>();
    private final AtomicLong expiresAtMs = new AtomicLong(0L);
    private final AtomicLong lastForceRefreshMs = new AtomicLong(0L);
    private final Object refreshLock = new Object();

    @org.springframework.beans.factory.annotation.Autowired
    public AuthCenterJwksVerifier() {
        this.httpClient = HttpClient.newBuilder()
                .connectTimeout(Duration.ofSeconds(2))
                .build();
        this.objectMapper = new ObjectMapper();
    }

    public AuthCenterJwksVerifier(boolean enabled, String jwksUrl, String expectedIssuer, String allowedAudiencesRaw) {
        this();
        this.enabled = enabled;
        this.jwksUrl = jwksUrl;
        this.expectedIssuer = expectedIssuer;
        this.allowedAudiencesRaw = allowedAudiencesRaw;
    }

    /**
     * 判断未验签令牌 Header 的算法是否为 RS256，防止与本地 PGU1 / 游客令牌混用。
     */
    public boolean isRs256Token(String token) {
        JsonNode header = parseUnverifiedHeader(token);
        return header != null && "RS256".equals(header.path("alg").asText("").trim());
    }

    /**
     * 严格校验 RS256 JWT 并解析身份声明；校验不通过返回 null。
     */
    public AuthCenterClaims verifyToken(String token) {
        if (!enabled || !StringUtils.hasText(token)) {
            return null;
        }
        String trimmed = token.trim();
        String[] parts = trimmed.split("\\.", -1);
        if (parts.length != 3 || parts[0].isEmpty() || parts[1].isEmpty() || parts[2].isEmpty()) {
            return null;
        }
        try {
            JsonNode header = objectMapper.readTree(Base64.getUrlDecoder().decode(parts[0]));
            if (!"RS256".equals(header.path("alg").asText("").trim())) {
                return null;
            }
            String kid = header.path("kid").asText("").trim();
            if (!StringUtils.hasText(kid)) {
                log.debug("[AuthCenterJwksVerifier] Rejected RS256 token without kid");
                return null;
            }
            RSAPublicKey pubKey = resolveKey(kid);
            if (pubKey == null) {
                log.debug("[AuthCenterJwksVerifier] Unknown JWKS kid={}", kid);
                return null;
            }

            byte[] signingInput = (parts[0] + "." + parts[1]).getBytes(StandardCharsets.US_ASCII);
            byte[] signatureBytes = Base64.getUrlDecoder().decode(parts[2]);
            Signature verifier = Signature.getInstance("SHA256withRSA");
            verifier.initVerify(pubKey);
            verifier.update(signingInput);
            if (!verifier.verify(signatureBytes)) {
                log.debug("[AuthCenterJwksVerifier] RS256 signature verification failed for kid={}", kid);
                return null;
            }

            JsonNode payload = objectMapper.readTree(Base64.getUrlDecoder().decode(parts[1]));
            if (!payload.isObject()) {
                return null;
            }

            // 强制要求 exp != null 且未过期
            JsonNode expNode = payload.get("exp");
            if (expNode == null || !expNode.isNumber()) {
                log.debug("[AuthCenterJwksVerifier] Rejected RS256 token without exp claim");
                return null;
            }
            long nowSec = Instant.now().getEpochSecond();
            long expSec = expNode.asLong();
            if (expSec + ALLOWED_CLOCK_SKEW_SECONDS < nowSec) {
                log.debug("[AuthCenterJwksVerifier] Rejected expired RS256 token (exp={})", expSec);
                return null;
            }

            JsonNode nbfNode = payload.get("nbf");
            if (nbfNode != null && nbfNode.isNumber()) {
                long nbfSec = nbfNode.asLong();
                if (nbfSec - ALLOWED_CLOCK_SKEW_SECONDS > nowSec) {
                    log.debug("[AuthCenterJwksVerifier] Rejected not-yet-valid RS256 token (nbf={})", nbfSec);
                    return null;
                }
            }

            String iss = textOrNull(payload.get("iss"));
            if (!isValidIssuer(iss)) {
                log.debug("[AuthCenterJwksVerifier] Issuer mismatch: iss={}", iss);
                return null;
            }

            String sub = textOrNull(payload.get("sub"));
            if (!StringUtils.hasText(sub)) {
                log.debug("[AuthCenterJwksVerifier] Rejected RS256 token without sub claim");
                return null;
            }

            if (!hasAllowedAudience(payload.get("aud"))) {
                log.debug("[AuthCenterJwksVerifier] Audience mismatch: aud={}", payload.get("aud"));
                return null;
            }

            return new AuthCenterClaims(
                    sub,
                    longOrNull(payload.get("legacy_oneid_id")),
                    textOrNull(payload.get("username")),
                    textOrNull(payload.get("name")),
                    textOrNull(payload.get("email")),
                    textOrNull(payload.get("phone")),
                    textOrNull(payload.get("role")),
                    textOrNull(payload.get("sid")),
                    textOrNull(payload.get("jti")),
                    expSec
            );
        } catch (Exception e) {
            log.debug("[AuthCenterJwksVerifier] RS256 token validation failed: {}", e.getMessage());
            return null;
        }
    }

    private JsonNode parseUnverifiedHeader(String token) {
        if (!StringUtils.hasText(token)) {
            return null;
        }
        String[] parts = token.trim().split("\\.", -1);
        if (parts.length != 3 || parts[0].isEmpty() || parts[1].isEmpty() || parts[2].isEmpty()) {
            return null;
        }
        try {
            return objectMapper.readTree(Base64.getUrlDecoder().decode(parts[0]));
        } catch (Exception e) {
            return null;
        }
    }

    private boolean isValidIssuer(String actualIssuer) {
        if (!StringUtils.hasText(expectedIssuer) || !StringUtils.hasText(actualIssuer)) {
            return false;
        }
        String normalizedActual = normalizeIssuer(actualIssuer);
        for (String candidate : expectedIssuer.split(",")) {
            if (StringUtils.hasText(candidate) && normalizeIssuer(candidate).equals(normalizedActual)) {
                return true;
            }
        }
        return false;
    }

    private static String normalizeIssuer(String issuer) {
        String s = issuer.trim();
        while (s.endsWith("/")) {
            s = s.substring(0, s.length() - 1);
        }
        return s;
    }

    private boolean hasAllowedAudience(JsonNode audNode) {
        if (audNode == null || audNode.isNull() || !StringUtils.hasText(allowedAudiencesRaw)) {
            return false;
        }
        Set<String> allowed = Arrays.stream(allowedAudiencesRaw.split(","))
                .map(String::trim)
                .filter(StringUtils::hasText)
                .collect(Collectors.toSet());
        if (allowed.isEmpty()) {
            return false;
        }
        if (audNode.isTextual()) {
            return allowed.contains(audNode.asText("").trim());
        }
        if (audNode.isArray()) {
            for (JsonNode item : audNode) {
                if (item.isTextual() && allowed.contains(item.asText("").trim())) {
                    return true;
                }
            }
        }
        return false;
    }

    private RSAPublicKey resolveKey(String kid) {
        if (!StringUtils.hasText(kid)) {
            return null;
        }
        long now = System.currentTimeMillis();
        Map<String, RSAPublicKey> cur = keyMap;
        if (now > expiresAtMs.get() || cur.isEmpty()) {
            refreshJwks(false);
            cur = keyMap;
        }
        RSAPublicKey found = cur.get(kid.trim());
        if (found != null) {
            return found;
        }
        if (now - lastForceRefreshMs.get() > UNKNOWN_KID_COOLDOWN_MS) {
            refreshJwks(true);
            cur = keyMap;
        }
        return cur.get(kid.trim());
    }

    void resetCooldownForTest() {
        lastForceRefreshMs.set(0L);
    }

    private void refreshJwks(boolean force) {
        synchronized (refreshLock) {
            long now = System.currentTimeMillis();
            if (!force && now <= expiresAtMs.get() && !keyMap.isEmpty()) {
                return;
            }
            if (force && now - lastForceRefreshMs.get() <= UNKNOWN_KID_COOLDOWN_MS) {
                return;
            }
            if (force) {
                lastForceRefreshMs.set(now);
            }
            if (!StringUtils.hasText(jwksUrl)) {
                return;
            }
            for (String candidateUrl : jwksUrl.split(",")) {
                String url = candidateUrl.trim();
                if (!StringUtils.hasText(url)) {
                    continue;
                }
                Map<String, RSAPublicKey> loaded = fetchJwksFromUrl(url);
                if (!loaded.isEmpty()) {
                    keyMap = loaded;
                    expiresAtMs.set(now + JWKS_CACHE_TTL_MS);
                    log.info("[AuthCenterJwksVerifier] Refreshed JWKS from {}, keys={}", url, loaded.size());
                    return;
                }
            }
        }
    }

    private Map<String, RSAPublicKey> fetchJwksFromUrl(String url) {
        Map<String, RSAPublicKey> parsed = new ConcurrentHashMap<>();
        try {
            HttpRequest req = HttpRequest.newBuilder()
                    .uri(URI.create(url))
                    .timeout(Duration.ofSeconds(3))
                    .header("Accept", "application/json")
                    .GET()
                    .build();
            HttpResponse<String> resp = httpClient.send(req, HttpResponse.BodyHandlers.ofString(StandardCharsets.UTF_8));
            if (resp.statusCode() != 200 || !StringUtils.hasText(resp.body())) {
                return parsed;
            }
            JsonNode root = objectMapper.readTree(resp.body());
            JsonNode keysNode = root.path("keys");
            if (!keysNode.isArray()) {
                return parsed;
            }
            KeyFactory kf = KeyFactory.getInstance("RSA");
            for (JsonNode k : keysNode) {
                if (!"RSA".equalsIgnoreCase(k.path("kty").asText(""))) {
                    continue;
                }
                String use = k.path("use").asText("").trim();
                if (StringUtils.hasText(use) && !"sig".equalsIgnoreCase(use)) {
                    continue;
                }
                String alg = k.path("alg").asText("").trim();
                if (StringUtils.hasText(alg) && !"RS256".equalsIgnoreCase(alg)) {
                    continue;
                }
                String kid = k.path("kid").asText("").trim();
                String nStr = k.path("n").asText("").trim();
                String eStr = k.path("e").asText("").trim();
                if (!StringUtils.hasText(kid) || !StringUtils.hasText(nStr) || !StringUtils.hasText(eStr)) {
                    continue;
                }
                byte[] nBytes = Base64.getUrlDecoder().decode(nStr);
                byte[] eBytes = Base64.getUrlDecoder().decode(eStr);
                if (nBytes.length < 128 || eBytes.length == 0) {
                    continue;
                }
                RSAPublicKey pub = (RSAPublicKey) kf.generatePublic(
                        new RSAPublicKeySpec(new BigInteger(1, nBytes), new BigInteger(1, eBytes)));
                parsed.put(kid, pub);
            }
        } catch (Exception e) {
            log.warn("[AuthCenterJwksVerifier] Failed to fetch JWKS from {}: {}", url, e.getMessage());
        }
        return parsed;
    }

    private static String textOrNull(JsonNode node) {
        if (node == null || node.isNull() || node.isMissingNode()) {
            return null;
        }
        String s = node.asText("").trim();
        return s.isEmpty() ? null : s;
    }

    private static Long longOrNull(JsonNode node) {
        if (node == null || node.isNull() || node.isMissingNode()) {
            return null;
        }
        if (node.isNumber()) {
            return node.asLong();
        }
        if (node.isTextual()) {
            String s = node.asText("").trim();
            if (!s.isEmpty()) {
                try {
                    return Long.parseLong(s);
                } catch (NumberFormatException ignored) {
                    return null;
                }
            }
        }
        return null;
    }

    public static final class AuthCenterClaims {
        private final String subject;
        private final Long legacyOneId;
        private final String username;
        private final String name;
        private final String email;
        private final String phone;
        private final String role;
        private final String sid;
        private final String jti;
        private final long expiresAtEpochSeconds;

        public AuthCenterClaims(
                String subject,
                Long legacyOneId,
                String username,
                String name,
                String email,
                String phone,
                String role,
                String sid,
                String jti,
                long expiresAtEpochSeconds) {
            this.subject = subject;
            this.legacyOneId = legacyOneId;
            this.username = username;
            this.name = name;
            this.email = email;
            this.phone = phone;
            this.role = role;
            this.sid = sid;
            this.jti = jti;
            this.expiresAtEpochSeconds = expiresAtEpochSeconds;
        }

        public String getSubject() { return subject; }
        public Long getLegacyOneId() { return legacyOneId; }
        public String getUsername() { return username; }
        public String getName() { return name; }
        public String getEmail() { return email; }
        public String getPhone() { return phone; }
        public String getRole() { return role; }
        public String getSid() { return sid; }
        public String getJti() { return jti; }
        public long getExpiresAtEpochSeconds() { return expiresAtEpochSeconds; }
    }
}
