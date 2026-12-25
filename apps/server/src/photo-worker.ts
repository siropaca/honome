export default {
  /** Rejects requests until the private photo storage routes are installed. */
  fetch(): Response {
    return new Response(null, { status: 404 })
  },
}
