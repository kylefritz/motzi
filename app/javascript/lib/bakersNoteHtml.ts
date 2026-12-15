// The markdown in a menu's note (the baker's note on /menu, the pizza chef's
// note for customers) as HTML. One renderer, so the pizza kitchen's Preview
// shows the note exactly as members will see it.
//
// Showdown passes raw HTML through, and pizza chefs (not only admins) write
// these notes, so the HTML is sanitized with DOMPurify before anyone sees it:
// formatting and links stay; <script>, on* handlers and javascript: links go.
import DOMPurify from "dompurify";
import { Converter } from "showdown";

export function bakersNoteHtml(note: string | null): string {
  const converter = new Converter({
    encodeEmails: false, // adds uncessary obfuscation to email addresses
    excludeTrailingPunctuationFromURLs: true,
    headerLevelStart: 3,
    simpleLineBreaks: true,
    simplifiedAutoLink: true,
  });
  return DOMPurify.sanitize(converter.makeHtml(note ?? ""));
}
