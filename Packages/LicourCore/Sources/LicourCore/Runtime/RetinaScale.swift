enum RetinaDPIAction: Equatable {
    case unchanged
    case write(UInt32)
    case deleteValue
}

func retinaDPIRestore(previous: UInt32?, applied: UInt32, current: UInt32?) -> RetinaDPIAction {
    guard current == applied else { return .unchanged }
    if let previous { return .write(previous) }
    return .deleteValue
}
