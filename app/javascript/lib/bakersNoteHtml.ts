// The markdown in a menu's note (the baker's note on /menu, the pizza chef's
// note for customers) as HTML. One renderer, so the pizza kitchen's Preview
// shows the note exactly as members will see it.
import { Converter } from "showdown";

export function bakersNoteHtml(note: string | null): string {
  const converter = new Converter({
    encodeEmails: false, // adds uncessary obfuscation to email addresses
    excludeTrailingPunctuationFromURLs: true,
    headerLevelStart: 3,
    simpleLineBreaks: true,
    simplifiedAutoLink: true,
  });
  return converter.makeHtml(note ?? "");
}
