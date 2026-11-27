# Define um Reply-To padrao para e-mails enviados pelo dominio que nao recebe respostas.
# Caixas de e-mail com outro remetente (ex.: IMAP/SMTP proprio) nao sao alteradas.
class ForceReplyTo
  def self.delivering_email(message)
    reply_to = ENV['MAILER_REPLY_TO']
    return if reply_to.blank?
    return unless Array(message.from).any? { |from| from.to_s.end_with?('@notify.3dbueno.com.br') }

    message.reply_to = reply_to
  end
end

ActiveSupport.on_load(:action_mailer) { register_interceptor(ForceReplyTo) }
