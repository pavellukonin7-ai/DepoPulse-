# DepoPulse на личном iPhone

Наличие исходников, Simulator.app или неподписанного xcarchive не означает готовность устанавливаемого IPA.
Базовый Simulator версии 0.2.0 уже проверен; расширенный XCUITest новой версии 0.2.1 ещё должен пройти.

Владелец подтвердил, что оплаченной подписки Apple Developer нет. Apple допускает личную проверку через Xcode Personal Team с обычным Apple Account. Нужен Mac с Xcode и подключённый iPhone. Профиль такой установки действует 7 дней, затем приложение требуется заново собрать и установить. Этот способ не предоставляет TestFlight или публикацию в App Store.

После успешных проверок на Mac: открыть apps/depopulse/ios/Runner.xcworkspace, выбрать Runner → Signing & Capabilities → Automatically manage signing и свою Personal Team, затем выбрать подключённый iPhone и Run. Учётные данные вводятся владельцем непосредственно в Xcode; пароль или закрытые ключи не передаются в чат и репозиторий. Если идентификатор ru.logicpulse.depopulse занят другой командой, нужно согласовать личный идентификатор перед первой установкой; самовольная смена идентификатора существующей установки недопустима.

Перед удалением/переустановкой сохраняйте график через Профиль → Сохранить резервную копию JSON. При переходе между разными bundle identifiers данные автоматически не переносятся. Полного подтверждения установки на физический iPhone пока нет.

Официальные источники Apple, проверены 28.12.2026:
- https://developer.apple.com/help/account/basics/about-your-developer-account/
- https://developer.apple.com/help/account/membership/programs-overview/
