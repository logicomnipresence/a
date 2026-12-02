import { moderationAPI } from "../../_lib/moderation-api.ts";

export const onRequest: PagesFunction<Env> = context =>
  moderationAPI.fetch(context.request, context.env);
