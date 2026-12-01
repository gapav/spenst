import { describe, expect, it } from "vitest";
import { accessStatus, accessStatusLabels, cleanInviteEmail } from "./athlete-access";
import { cleanCode, codeRequestProblem, verifyProblem } from "./sign-in";

describe("accessStatus", () => {
  it("has no account when nothing is linked", () => {
    expect(accessStatus(null)).toBe("none");
    expect(accessStatus(undefined)).toBe("none");
  });
  it("is invited while the linked login has never signed in", () => {
    expect(accessStatus({ profileId: "p", email: "a@b.no", lastSignInAt: null })).toBe("invited");
  });
  it("is active once the login has signed in", () => {
    expect(accessStatus({ profileId: "p", email: "a@b.no", lastSignInAt: "2026-12-01T10:00:00Z" })).toBe("active");
  });
  it("labels each status", () => {
    expect(accessStatusLabels).toEqual({ none: "No account", invited: "Invited", active: "Active" });
  });
});

describe("cleanInviteEmail", () => {
  it("trims and lower-cases", () => {
    expect(cleanInviteEmail("  Ida.K@Club.NO ")).toEqual({ email: "ida.k@club.no" });
  });
  it.each(["", "   ", "ida", "ida@", "@club.no", "ida@club", "ida k@club.no", "ida@club.", 42, null])("refuses %j", (value) => {
    expect(cleanInviteEmail(value)).toHaveProperty("problem");
  });
});

describe("sign-in codes", () => {
  it("accepts six digits with spaces or a dash", () => {
    expect(cleanCode(" 123 456 ")).toBe("123456");
    expect(cleanCode("123-456")).toBe("123456");
    expect(cleanCode("12345")).toBeNull();
    expect(cleanCode("12345a")).toBeNull();
  });
  it("shows the same screen for an address with no account", () => {
    expect(codeRequestProblem(null)).toBeNull();
    expect(codeRequestProblem({ status: 422, code: "otp_disabled", message: "Signups not allowed for otp" })).toBeNull();
    expect(codeRequestProblem({ status: 400, code: "user_not_found" })).toBeNull();
  });
  it("says so when rate-limited, offline or the server fails", () => {
    expect(codeRequestProblem({ status: 429, code: "over_email_send_rate_limit" })).toMatch(/Wait a minute/);
    expect(codeRequestProblem({ status: 0 })).toMatch(/connection/);
    expect(codeRequestProblem({ status: 500 })).toMatch(/Couldn’t send/);
  });
  it("explains a refused code", () => {
    expect(verifyProblem({ status: 403, code: "otp_expired" })).toMatch(/expired/);
    expect(verifyProblem({ status: 400 })).toMatch(/wrong/);
    expect(verifyProblem({ status: 429 })).toMatch(/Too many/);
  });
});
