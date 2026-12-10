@icon("res://addons/ss-gameforge-state-machine/icons/state_base.svg")
class_name StateBase extends Node
## One state of a StateMachine: a direct child of the machine.
##
## Other states can hold a reference to it (rename-safe, kept in sync by the
## editor) and transition with `state_machine.change_to(ref)`.

var controlled_node:Node

var state_machine:StateMachine


func start():
	pass

func end():
	pass
