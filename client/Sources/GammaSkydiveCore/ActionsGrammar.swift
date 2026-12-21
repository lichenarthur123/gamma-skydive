import Foundation

/// EBNF grammars sent as `guided_grammar` for `POST /v1/chat/completions`.
public enum ActionsGrammar {
    /// Covers every verb in `Verb` and the client's line parser grammar.
    public static let ebnf = #"""
root ::= line ("\n" line)*
line ::= click | double | right_click | move | drag | scroll | type | select | append | focus | press | open | wait | point | say | done | fail

target ::= "#" [0-9]+ | [0-9]+ " " [0-9]+
button ::= "left" | "right" | "middle"
button_opt ::= " " button | ""
count ::= "1" | "2" | "3"
count_opt ::= " " count | ""

click ::= "click " target button_opt count_opt
double ::= "double " target
right_click ::= "right " target
move ::= "move " target
drag ::= "drag " [0-9]+ " " [0-9]+ " " [0-9]+ " " [0-9]+
scroll ::= "scroll " target " dy " "-"? [0-9]+ | "scroll " target " " "-"? [0-9]+
type ::= "type " string | "type #" [0-9]+ " " string
select ::= "select #" [0-9]+ " " string
append ::= "append " string | "append #" [0-9]+ " " string
focus ::= "focus #" [0-9]+
press ::= "press " chord
open ::= "open " string
wait ::= "wait " [0-9]+
point ::= "point " target (" " string)?
say ::= "say " string
done ::= "done " string
fail ::= "fail " string

chord ::= key ("+" key)*
key ::= "cmd" | "command" | "ctrl" | "control" | "alt" | "option" | "shift" | "return" | "enter" | "tab" | "escape" | "esc" | "space" | "up" | "down" | "left" | "right" | "backspace" | "delete" | "home" | "end" | "pageup" | "pagedown" | "f1" | "f2" | "f3" | "f4" | "f5" | "f6" | "f7" | "f8" | "f9" | "f10" | "f11" | "f12" | [a-z0-9] | "-" | "=" | "[" | "]" | ";" | "," | "." | "/"

string ::= "\"" char* "\""
char ::= [^"\\\n] | "\\" ["\\" "n" "t"]
"""#

    /// Grammar for the `done` verification verdict.
    public static let verifyEBNF = #"""
root ::= verdict " " string
verdict ::= "ok" | "reject" | "unknown"
string ::= "\"" char* "\""
char ::= [^"\\\n] | "\\" ["\\" "n" "t"]
"""#
}
