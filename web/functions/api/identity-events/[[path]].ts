import { identityEventsAPI } from "../../_lib/identity-events-api.ts";

export const onRequest: PagesFunction<Env> = context =>
  identityEventsAPI.fetch(context.request, context.env);
