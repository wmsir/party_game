package com.partygame;

import com.partygame.controller.WebPlayController;
import com.partygame.entity.User;
import com.partygame.repository.UserRepository;
import com.partygame.security.AuthCenterJwksVerifier;
import com.partygame.security.UserAuthService;
import com.sun.net.httpserver.HttpServer;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.mockito.Mockito;
import org.springframework.http.ResponseEntity;

import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.security.PrivateKey;
import java.security.Signature;
import java.security.interfaces.RSAPublicKey;
import java.time.Instant;
import java.util.Base64;
import java.util.Optional;
import java.util.concurrent.atomic.AtomicReference;

import static org.junit.jupiter.api.Assertions.*;

class AuthCenterJwksVerifierTest {

    private HttpServer jwksServer;
    private final AtomicReference<String> jwksBody = new AtomicReference<>("{}");
    private String jwksUrl;
    private KeyPair keyPair1;
    private KeyPair keyPair2;

    @BeforeEach
    void setUp() throws Exception {
        KeyPairGenerator kpg = KeyPairGenerator.getInstance("RSA");
        kpg.initialize(2048);
        keyPair1 = kpg.generateKeyPair();
        keyPair2 = kpg.generateKeyPair();

        jwksBody.set(buildJwksJson("fwpt-pg-1", (RSAPublicKey) keyPair1.getPublic()));
        jwksServer = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
        jwksServer.createContext("/.well-known/jwks.json", exchange -> {
            byte[] payload = jwksBody.get().getBytes(StandardCharsets.UTF_8);
            exchange.getResponseHeaders().add("Content-Type", "application/json");
            exchange.sendResponseHeaders(200, payload.length);
            try (OutputStream os = exchange.getResponseBody()) {
                os.write(payload);
            }
        });
        jwksServer.start();
        jwksUrl = "http://127.0.0.1:" + jwksServer.getAddress().getPort() + "/.well-known/jwks.json";
    }

    @AfterEach
    void tearDown() {
        if (jwksServer != null) {
            jwksServer.stop(0);
        }
    }

    @Test
    void verifiesValidRs256TokenAndAuthenticatesBoundUserAlongsideLocalTokens() throws Exception {
        AuthCenterJwksVerifier verifier = new AuthCenterJwksVerifier(
                true, jwksUrl, "https://fwpt.cn/auth,https://auth.fwpt.cn", "party-game,party,fwpt-all");

        long exp = Instant.now().getEpochSecond() + 300;
        String payload = String.format(
                "{\"iss\":\"https://fwpt.cn/auth\",\"sub\":\"usr_ac_9001\",\"aud\":[\"party-game\",\"fwpt-all\"],\"exp\":%d,\"legacy_oneid_id\":55123,\"username\":\"player_one\",\"name\":\"桌游达人\"}",
                exp);
        String rs256Token = signRs256("fwpt-pg-1", payload, keyPair1.getPrivate());

        assertTrue(verifier.isRs256Token(rs256Token));
        AuthCenterJwksVerifier.AuthCenterClaims claims = verifier.verifyToken(rs256Token);
        assertNotNull(claims);
        assertEquals("usr_ac_9001", claims.getSubject());
        assertEquals(55123L, claims.getLegacyOneId());
        assertEquals("player_one", claims.getUsername());
        assertEquals("桌游达人", claims.getName());

        UserRepository repo = Mockito.mock(UserRepository.class);
        User boundUser = User.builder().id("usr_oneid_55123").username("player_one").nickname("桌游达人").build();
        Mockito.when(repo.findById("usr_ac_9001")).thenReturn(Optional.empty());
        Mockito.when(repo.findByUsername("usr_ac_9001")).thenReturn(Optional.empty());
        Mockito.when(repo.findById("usr_oneid_55123")).thenReturn(Optional.of(boundUser));

        UserAuthService authService = new UserAuthService(repo, verifier);
        authService.init();

        User authed = authService.authenticate("Bearer " + rs256Token);
        assertNotNull(authed);
        assertEquals("usr_oneid_55123", authed.getId());

        // Existing PGU1 guest/local token flow still works seamlessly
        String localTok = authService.issueSignedToken("GUEST_1");
        User guest = User.builder().id("GUEST_1").isGuest(true).token(localTok).build();
        Mockito.when(repo.findById("GUEST_1")).thenReturn(Optional.of(guest));
        User authedGuest = authService.authenticate("Bearer " + localTok);
        assertNotNull(authedGuest);
        assertEquals("GUEST_1", authedGuest.getId());
    }

    @Test
    void rejectsMissingExpExpiredWrongIssuerWrongAudienceAndTamperedSignature() throws Exception {
        AuthCenterJwksVerifier verifier = new AuthCenterJwksVerifier(
                true, jwksUrl, "https://fwpt.cn/auth", "party-game,fwpt-all");
        long now = Instant.now().getEpochSecond();

        String missingExp = signRs256("fwpt-pg-1",
                "{\"iss\":\"https://fwpt.cn/auth\",\"sub\":\"u1\",\"aud\":\"party-game\"}",
                keyPair1.getPrivate());
        assertNull(verifier.verifyToken(missingExp));

        String expired = signRs256("fwpt-pg-1",
                String.format("{\"iss\":\"https://fwpt.cn/auth\",\"sub\":\"u1\",\"aud\":\"party-game\",\"exp\":%d}", now - 120),
                keyPair1.getPrivate());
        assertNull(verifier.verifyToken(expired));

        String wrongIss = signRs256("fwpt-pg-1",
                String.format("{\"iss\":\"https://bad.example/auth\",\"sub\":\"u1\",\"aud\":\"party-game\",\"exp\":%d}", now + 120),
                keyPair1.getPrivate());
        assertNull(verifier.verifyToken(wrongIss));

        String wrongAud = signRs256("fwpt-pg-1",
                String.format("{\"iss\":\"https://fwpt.cn/auth\",\"sub\":\"u1\",\"aud\":\"other-app\",\"exp\":%d}", now + 120),
                keyPair1.getPrivate());
        assertNull(verifier.verifyToken(wrongAud));

        String wrongKey = signRs256("fwpt-pg-1",
                String.format("{\"iss\":\"https://fwpt.cn/auth\",\"sub\":\"u1\",\"aud\":\"party-game\",\"exp\":%d}", now + 120),
                keyPair2.getPrivate());
        assertNull(verifier.verifyToken(wrongKey));

        String algNone = Base64.getUrlEncoder().withoutPadding().encodeToString("{\"alg\":\"none\"}".getBytes(StandardCharsets.UTF_8))
                + "." + Base64.getUrlEncoder().withoutPadding().encodeToString(
                String.format("{\"iss\":\"https://fwpt.cn/auth\",\"sub\":\"u1\",\"aud\":\"party-game\",\"exp\":%d}", now + 120)
                        .getBytes(StandardCharsets.UTF_8))
                + ".sig";
        assertFalse(verifier.isRs256Token(algNone));
        assertNull(verifier.verifyToken(algNone));
    }

    @Test
    void webPlayPageIncludesPrivacySafeDevicePingTelemetry() {
        UserRepository repo = Mockito.mock(UserRepository.class);
        UserAuthService authService = new UserAuthService(repo);
        WebPlayController controller = new WebPlayController(repo, authService);

        ResponseEntity<String> resp = controller.playPage(null, "", "", "take6", "", "games", "");
        assertEquals(200, resp.getStatusCode().value());
        String html = resp.getBody();
        assertNotNull(html);
        assertTrue(html.contains("/api/v1/inquiry/device-ping"));
        assertTrue(html.contains("appKey: 'party'"));
        assertTrue(html.contains("platform: 'web'"));
        assertTrue(html.contains("fwpt_device_id"));
        assertTrue(html.contains("fwpt_telemetry_optout"));
    }

    private static String signRs256(String kid, String payloadJson, PrivateKey privateKey) throws Exception {
        String headerJson = "{\"alg\":\"RS256\",\"typ\":\"JWT\",\"kid\":\"" + kid + "\"}";
        Base64.Encoder enc = Base64.getUrlEncoder().withoutPadding();
        String signingInput = enc.encodeToString(headerJson.getBytes(StandardCharsets.UTF_8))
                + "." + enc.encodeToString(payloadJson.getBytes(StandardCharsets.UTF_8));
        Signature sig = Signature.getInstance("SHA256withRSA");
        sig.initSign(privateKey);
        sig.update(signingInput.getBytes(StandardCharsets.US_ASCII));
        return signingInput + "." + enc.encodeToString(sig.sign());
    }

    private static String buildJwksJson(String kid, RSAPublicKey pub) {
        byte[] nBytes = unsignedBytes(pub.getModulus().toByteArray());
        byte[] eBytes = unsignedBytes(pub.getPublicExponent().toByteArray());
        String n = Base64.getUrlEncoder().withoutPadding().encodeToString(nBytes);
        String e = Base64.getUrlEncoder().withoutPadding().encodeToString(eBytes);
        return "{\"keys\":[{\"kty\":\"RSA\",\"use\":\"sig\",\"alg\":\"RS256\",\"kid\":\""
                + kid + "\",\"n\":\"" + n + "\",\"e\":\"" + e + "\"}]}";
    }

    private static byte[] unsignedBytes(byte[] raw) {
        if (raw.length > 1 && raw[0] == 0) {
            byte[] stripped = new byte[raw.length - 1];
            System.arraycopy(raw, 1, stripped, 0, stripped.length);
            return stripped;
        }
        return raw;
    }
}
