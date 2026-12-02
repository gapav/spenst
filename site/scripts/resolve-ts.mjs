// Lets Node run app modules from lib/ directly: they import each other without
// the `.ts` extension (as Next and Vitest resolve them), which Node's own
// resolver does not try. Used as `node --import ./scripts/resolve-ts.mjs …`.
import { register } from "node:module";

register("data:text/javascript," + encodeURIComponent(`
export async function resolve(specifier, context, next) {
  try {
    return await next(specifier, context);
  } catch (error) {
    if (error?.code === "ERR_MODULE_NOT_FOUND" && specifier.startsWith(".") && !/\\.[cm]?[jt]sx?$/.test(specifier)) return next(specifier + ".ts", context);
    throw error;
  }
}
`));
